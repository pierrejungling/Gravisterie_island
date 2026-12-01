// SPDX-License-Identifier: MIT
import Foundation
import Network

/// As little of MQTT 3.1.1 as following a printer takes: connect, subscribe, ask once, listen.
enum MQTT {
    enum Packet: Equatable {
        case connected(code: UInt8)
        case subscribed
        case message(topic: String, payload: Data)
        case other
    }

    static func string(_ text: String) -> Data {
        let bytes = Data(text.utf8)
        return Data([UInt8(bytes.count >> 8), UInt8(bytes.count & 0xFF)]) + bytes
    }

    static func packet(_ header: UInt8, _ body: Data) -> Data {
        var length = body.count
        var data = Data([header])
        repeat {
            var byte = UInt8(length % 128)
            length /= 128
            if length > 0 { byte |= 0x80 }
            data.append(byte)
        } while length > 0
        return data + body
    }

    static func connect(client: String, user: String, password: String, keepAlive: UInt16) -> Data {
        // Protocol name and level, then user + password + clean session.
        var body = string("MQTT") + Data([4, 0xC2, UInt8(keepAlive >> 8), UInt8(keepAlive & 0xFF)])
        body += string(client) + string(user) + string(password)
        return packet(0x10, body)
    }

    static func subscribe(_ topic: String) -> Data { packet(0x82, Data([0, 1]) + string(topic) + Data([0])) }
    static func publish(_ topic: String, _ payload: Data) -> Data { packet(0x30, string(topic) + payload) }
    static let ping = Data([0xC0, 0])

    /// Takes the first whole packet off `buffer`; nil while more bytes are needed.
    static func next(in buffer: inout Data) throws -> Packet? {
        var length = 0
        var shift = 0
        var index = buffer.startIndex + 1
        while true {
            guard index < buffer.endIndex else { return nil }
            let byte = buffer[index]
            length |= Int(byte & 0x7F) << shift
            index += 1
            if byte & 0x80 == 0 { break }
            shift += 7
            if shift > 21 { throw CocoaError(.coderReadCorrupt) }
        }
        guard length <= 4_000_000 else { throw CocoaError(.coderReadCorrupt) }
        guard buffer.endIndex - index >= length else { return nil }
        let header = buffer[buffer.startIndex]
        let body = Data(buffer[index..<index + length])
        buffer = Data(buffer[(index + length)...])
        switch header >> 4 {
        case 2: return .connected(code: body.count > 1 ? body[1] : 0xFF)
        case 9: return .subscribed
        case 3:
            guard body.count >= 2 else { return .other }
            let count = Int(body[0]) << 8 | Int(body[1])
            var start = 2 + count
            if header & 0x06 != 0 { start += 2 }  // a message sent with a receipt carries its number
            guard body.count >= start else { return .other }
            return .message(
                topic: String(decoding: body[2..<2 + count], as: UTF8.self), payload: Data(body[start...]))
        default: return .other
        }
    }
}

/// One TLS connection to Bambu's broker, following one printer. The certificate is checked as usual.
@MainActor
final class PrinterLink {
    enum Event {
        case up, report(Data), refused, down
    }

    private var connection: NWConnection?
    private var buffer = Data()
    private var heartbeat: Task<Void, Never>?
    private var lastHeard = Date.now
    private var report: (@MainActor (Event) -> Void)?

    func open(_ account: BambuSession, device: String, report: @escaping @MainActor (Event) -> Void) {
        close()
        self.report = report
        let connection = NWConnection(host: NWEndpoint.Host(BambuCloud.broker), port: 8883, using: .tls)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            MainActor.assumeIsolated {
                guard let self, let connection, connection === self.connection else { return }
                switch state {
                case .ready:
                    self.send(
                        MQTT.connect(
                            client: "gravisterie-island-\(UUID().uuidString.prefix(8))", user: account.username,
                            password: account.token, keepAlive: 60))
                    self.read(connection, device: device)
                case .failed, .waiting: self.fail(.down)
                default: break
                }
            }
        }
        lastHeard = .now
        connection.start(queue: .main)
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self else { return }
                // The broker answers each ping: silence this long means the line is dead.
                if Date.now.timeIntervalSince(lastHeard) > 100 { return fail(.down) }
                send(MQTT.ping)
            }
        }
    }

    func close() {
        heartbeat?.cancel()
        heartbeat = nil
        connection?.cancel()
        connection = nil
        report = nil
        buffer = Data()
    }

    private func fail(_ event: Event) {
        let report = report
        close()
        report?(event)
    }

    private func send(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    private func read(_ connection: NWConnection, device: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self, connection === self.connection else { return }
                if let data {
                    self.lastHeard = .now
                    self.buffer += data
                    do {
                        while connection === self.connection, let packet = try MQTT.next(in: &self.buffer) {
                            self.take(packet, device: device)
                        }
                    } catch { return self.fail(.down) }
                }
                guard connection === self.connection else { return }
                if done || error != nil { return self.fail(.down) }
                self.read(connection, device: device)
            }
        }
    }

    private func take(_ packet: MQTT.Packet, device: String) {
        switch packet {
        case .connected(let code):
            // 4 and 5: a bad name or password, or not allowed.
            guard code == 0 else { return fail(code == 4 || code == 5 ? .refused : .down) }
            send(MQTT.subscribe("device/\(device)/report"))
        case .subscribed:
            // The only thing ever sent to the printer: "tell me everything", once per connection.
            send(
                MQTT.publish(
                    "device/\(device)/request", Data(#"{"pushing":{"sequence_id":"0","command":"pushall"}}"#.utf8)))
            report?(.up)
        case .message(_, let payload): report?(.report(payload))
        case .other: break
        }
    }
}
