// SPDX-License-Identifier: MIT
import Darwin
import Foundation
import IOKit

// The fan helper: a small program that runs with administrator rights so the app can ask the Mac's
// fans for a speed. It does exactly four things (report, give the fans back, run them at their top
// speed, run them at a chosen fraction of their range), answers only the user who installed it, and
// gives the fans back to the system by itself when the app goes quiet or the chip gets hot.
//
// Usage: gravisterie-fan-helper daemon --uid N [--socket PATH] [--dry-run]
//        gravisterie-fan-helper restore      (gives the fans back and exits)
//        gravisterie-fan-helper version

setvbuf(stdout, nil, _IOLBF, 0)

enum Mode: Equatable {
    case auto, manual(Double), maximum
}

final class Controller: @unchecked Sendable {
    let smc: SMCReader
    let temperatures = TemperatureReader()
    let dryRun: Bool
    private(set) var mode = Mode.auto
    private(set) var released: String?
    private var contact = Date()
    private var unlocked = false

    init?(dryRun: Bool) {
        guard let smc = SMCReader() else { return nil }
        self.smc = smc
        self.dryRun = dryRun
    }

    var hottest: Double? {
        temperatures?.read().filter { $0.key.hasPrefix("PMU tdie") }.map(\.value).max()
    }

    func touch() { contact = Date() }

    // MARK: Fans

    /// Takes the fans for ourselves at `percent` of their range.
    private func drive(percent: Double) -> Bool {
        let fans = smc.fans()
        guard !fans.isEmpty else { return false }
        if dryRun {
            log("dry run: would set \(fans.count) fans to \(percent) %")
            return true
        }
        // Some Macs ask for the test key before they accept a manual mode.
        if smc.has("Ftst"), !unlocked { unlocked = smc.writeByte("Ftst", 1) || unlocked }
        var all = true
        for fan in fans {
            let target = FanProtocol.targetRPM(percent: percent, minimum: fan.minimum, maximum: fan.maximum)
            var done = false
            // The system may take the fan back at once; ask up to three times.
            for attempt in 0..<3 where !done {
                if attempt > 0 { usleep(150_000) }
                let mode = smc.has("F\(fan.id)md") ? "F\(fan.id)md" : "F\(fan.id)Md"
                _ = smc.writeByte(mode, 1)
                _ = smc.writeFloat("F\(fan.id)Tg", Float(target))
                done = abs((smc.value("F\(fan.id)Tg") ?? -1) - target) < 2
            }
            all = all && done
        }
        return all
    }

    func setMode(_ new: Mode) -> Bool {
        released = nil
        switch new {
        case .auto:
            restore()
            return true
        case .maximum:
            guard drive(percent: 100) else { restore(); return false }
            mode = .maximum
            return true
        case .manual(let percent):
            guard drive(percent: percent) else { restore(); return false }
            mode = .manual(percent)
            return true
        }
    }

    /// Gives the fans back to the system.
    func restore() {
        mode = .auto
        guard !dryRun else { return }
        for fan in smc.fans() {
            _ = smc.writeByte(smc.has("F\(fan.id)md") ? "F\(fan.id)md" : "F\(fan.id)Md", 0)
        }
        if smc.has("Ftst") { _ = smc.writeByte("Ftst", 0) }
        unlocked = false
    }

    /// Every two seconds: keep our speed if the system takes it back, and stop when it's time.
    func tick() {
        guard mode != .auto else { return }
        if let reason = FanProtocol.releaseReason(hottest: hottest, quietFor: Date().timeIntervalSince(contact)) {
            log("giving the fans back: \(reason)")
            restore()
            released = reason
            return
        }
        switch mode {
        case .maximum: _ = drive(percent: 100)
        case .manual(let percent): _ = drive(percent: percent)
        case .auto: break
        }
    }

    func response() -> FanProtocol.Response {
        var reply = FanProtocol.Response(ok: true)
        switch mode {
        case .auto: reply.mode = "auto"
        case .maximum:
            reply.mode = "max"
            reply.percent = 100
        case .manual(let percent):
            reply.mode = "manual"
            reply.percent = percent
        }
        reply.released = released
        return reply
    }

    func handle(_ request: FanProtocol.Request) -> FanProtocol.Response {
        touch()
        var ok = true
        switch request.cmd {
        case "status": break
        case "auto": ok = setMode(.auto)
        case "max": ok = setMode(.maximum)
        case "set":
            guard let percent = request.percent, percent.isFinite else {
                return FanProtocol.Response(ok: false, message: "pourcentage manquant")
            }
            ok = setMode(.manual(min(max(percent, 0), 100)))
        default: return FanProtocol.Response(ok: false, message: "commande inconnue")
        }
        var reply = response()
        reply.ok = ok
        if !ok { reply.message = "le Mac n'a pas accepté cette vitesse" }
        return reply
    }
}

func log(_ message: String) { print("[fan-helper] \(message)") }

// MARK: Socket

func listen(path: String, uid: uid_t) -> Int32? {
    unlink(path)
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return nil }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8CString)
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutablePointer(to: &address.sun_path) {
        $0.withMemoryRebound(to: CChar.self, capacity: bytes.count) { for (index, byte) in bytes.enumerated() { $0[index] = byte } }
    }
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard bound == 0, listen(descriptor, 4) == 0 else { close(descriptor); return nil }
    chown(path, uid, 0)
    chmod(path, 0o600)
    return descriptor
}

/// Whether the other end of `client` is `uid`.
func isUser(_ client: Int32, _ uid: uid_t) -> Bool {
    var peer: uid_t = 0
    var group: gid_t = 0
    return getpeereid(client, &peer, &group) == 0 && peer == uid
}

func readLine(_ client: Int32) -> Data? {
    var line = Data()
    var byte: UInt8 = 0
    while line.count < FanProtocol.maxLine {
        let count = read(client, &byte, 1)
        if count <= 0 { return line.isEmpty ? nil : line }
        if byte == 10 { return line }
        line.append(byte)
    }
    return nil
}

func serve(_ controller: Controller, socket descriptor: Int32, uid: uid_t, queue: DispatchQueue) {
    while true {
        let client = accept(descriptor, nil, nil)
        if client < 0 { continue }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        defer { close(client) }
        guard isUser(client, uid) else {
            log("refused a connection from another user")
            continue
        }
        while let line = readLine(client) {
            guard let request = try? JSONDecoder().decode(FanProtocol.Request.self, from: line) else { break }
            let reply = queue.sync { controller.handle(request) }
            guard let data = FanProtocol.encode(reply) else { break }
            _ = data.withUnsafeBytes { write(client, $0.baseAddress, data.count) }
        }
    }
}

// MARK: Entry

func runDaemon(arguments: [String]) -> Never {
    var uid: uid_t?
    var path = FanProtocol.socketPath
    var dry = false
    var rest = arguments
    while let flag = rest.first {
        rest.removeFirst()
        switch flag {
        case "--uid":
            uid = rest.first.flatMap { uid_t($0) }
            if !rest.isEmpty { rest.removeFirst() }
        case "--socket":
            if let value = rest.first {
                path = value
                rest.removeFirst()
            }
        case "--dry-run": dry = true
        default: break
        }
    }
    guard let uid, let controller = Controller(dryRun: dry) else {
        log("missing --uid, or no fan controller on this Mac")
        exit(1)
    }
    // Whatever the state was when we started, begin by giving the fans back.
    controller.restore()
    guard let descriptor = listen(path: path, uid: uid) else {
        log("could not listen on \(path)")
        exit(1)
    }
    let queue = DispatchQueue(label: "fan-helper")
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + 2, repeating: 2)
    timer.setEventHandler { controller.tick() }
    timer.resume()
    var sources: [DispatchSourceSignal] = []
    for signalNumber in [SIGTERM, SIGINT, SIGHUP] {
        signal(signalNumber, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: queue)
        source.setEventHandler {
            controller.restore()
            unlink(path)
            exit(0)
        }
        source.resume()
        sources.append(source)
    }
    log("ready on \(path) for user \(uid)\(dry ? " (dry run)" : "")")
    DispatchQueue.global().async { serve(controller, socket: descriptor, uid: uid, queue: queue) }
    withExtendedLifetime(sources) { dispatchMain() }
}

func runRestore() {
    guard let controller = Controller(dryRun: false) else { exit(1) }
    controller.restore()
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "version": print(FanProtocol.version)
case "restore": runRestore()
case "daemon": runDaemon(arguments: Array(arguments.dropFirst()))
default:
    print("usage: gravisterie-fan-helper daemon --uid N | restore | version")
    exit(2)
}
