// SPDX-License-Identifier: MIT
import AppKit
import Foundation

/// The app's end of the conversation with the fan helper. Every call can fail, and then says so with
/// nil: the helper may not be installed, or may not be running.
struct FanHelperClient: Sendable {
    var path = FanProtocol.socketPath

    func request(_ request: FanProtocol.Request) async -> FanProtocol.Response? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: send(request))
            }
        }
    }

    private func send(_ request: FanProtocol.Request) -> FanProtocol.Response? {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var timeout = timeval(tv_sec: 4, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutablePointer(to: &address.sun_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: bytes.count) {
                for (index, byte) in bytes.enumerated() { $0[index] = byte }
            }
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0, let data = FanProtocol.encode(request) else { return nil }
        let written = data.withUnsafeBytes { write(descriptor, $0.baseAddress, data.count) }
        guard written == data.count else { return nil }
        var line = Data()
        var byte: UInt8 = 0
        while line.count < FanProtocol.maxLine {
            let count = read(descriptor, &byte, 1)
            if count <= 0 { break }
            if byte == 10 { break }
            line.append(byte)
        }
        return try? JSONDecoder().decode(FanProtocol.Response.self, from: line)
    }
}

/// Installs or removes the helper, which asks for the Mac's administrator password the way System
/// Settings does. The program is copied to a folder only the system can write, so changing the app
/// later can't change what runs with those rights.
enum FanHelperInstaller {
    /// The helper that ships inside the app.
    static var bundled: URL? { Bundle.main.url(forAuxiliaryExecutable: "gravisterie-fan-helper") }

    private static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func plist(uid: uid_t) -> String {
        let items = [FanProtocol.installedPath, "daemon", "--uid", "\(uid)"].map { "<string>\($0)</string>" }.joined()
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
            + "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\"><plist version=\"1.0\"><dict>"
            + "<key>Label</key><string>\(FanProtocol.label)</string>"
            + "<key>ProgramArguments</key><array>\(items)</array>"
            + "<key>RunAtLoad</key><true/><key>KeepAlive</key><true/></dict></plist>"
    }

    static func installScript(source: String, uid: uid_t) -> String {
        let target = FanProtocol.installedPath
        let list = FanProtocol.daemonPlist
        return [
            "/bin/launchctl bootout system/\(FanProtocol.label) 2>/dev/null; true",
            "/bin/mkdir -p /Library/PrivilegedHelperTools",
            "/usr/bin/install -m 755 -o root -g wheel \(quoted(source)) \(quoted(target))",
            "/usr/bin/printf '%s' \(quoted(plist(uid: uid))) > \(quoted(list))",
            "/usr/sbin/chown root:wheel \(quoted(list))",
            "/bin/chmod 644 \(quoted(list))",
            "/bin/launchctl bootstrap system \(quoted(list))",
        ].joined(separator: " && ")
    }

    static var removeScript: String {
        "/bin/launchctl bootout system/\(FanProtocol.label) 2>/dev/null; "
            + "/bin/rm -f \(quoted(FanProtocol.daemonPlist)) \(quoted(FanProtocol.installedPath)); true"
    }

    /// Runs `script` as an administrator. Returns nil on success, else what to tell the user.
    static func runAsAdministrator(_ script: String, prompt: String) async -> String? {
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let promptText = prompt.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with prompt \"\(promptText)\" with administrator privileges"
        let result = await Subprocess.run("/usr/bin/osascript", ["-e", source])
        if result.status == 0 { return nil }
        // The user cancelling the password sheet is not a failure to report.
        return result.output.isEmpty ? "L'installation a été annulée." : "L'installation a échoué."
    }

    static func install() async -> String? {
        guard let source = bundled?.path else { return "Le programme d'assistance n'est pas dans l'app." }
        return await runAsAdministrator(
            installScript(source: source, uid: getuid()),
            prompt: "Gravisterie Island veut installer son programme de pilotage des ventilateurs.")
    }

    static func remove() async -> String? {
        await runAsAdministrator(removeScript, prompt: "Gravisterie Island veut retirer son programme de pilotage des ventilateurs.")
    }
}
