// SPDX-License-Identifier: MIT
// The pieces of RTSP (RFC 2326) and of H.264 over RTP (RFC 6184) that the printer's camera takes.
import CryptoKit
import Foundation

enum RTSP {
    struct Response: Equatable {
        var status: Int
        /// Names in lowercase.
        var headers: [String: String]
        var body: Data
    }

    enum Piece: Equatable {
        case video(channel: UInt8, packet: Data)
        case response(Response)
    }

    /// Takes the next whole piece off the stream, which mixes media frames ("$") and replies; nil
    /// while more bytes are needed.
    static func next(in buffer: inout Data) throws -> Piece? {
        guard let first = buffer.first else { return nil }
        if first == UInt8(ascii: "$") {
            guard buffer.count >= 4 else { return nil }
            let start = buffer.startIndex
            let length = Int(buffer[start + 2]) << 8 | Int(buffer[start + 3])
            guard buffer.count >= 4 + length else { return nil }
            let piece = Piece.video(channel: buffer[start + 1], packet: Data(buffer[start + 4..<start + 4 + length]))
            buffer = Data(buffer[(start + 4 + length)...])
            return piece
        }
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            if buffer.count > 32_000 { throw CocoaError(.coderReadCorrupt) }
            return nil
        }
        let lines = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
            .components(separatedBy: "\r\n")
        let words = (lines.first ?? "").split(separator: " ")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            // Of two ways to sign in, keep the one that doesn't send the code itself.
            if name == "www-authenticate", headers[name]?.hasPrefix("Digest") == true { continue }
            headers[name] = value
        }
        let length = headers["content-length"].flatMap(Int.init) ?? 0
        guard length >= 0, length <= 100_000 else { throw CocoaError(.coderReadCorrupt) }
        guard buffer.endIndex - end.upperBound >= length else { return nil }
        // A request from the server reads as status 0.
        let status = words.count > 1 && words[0].hasPrefix("RTSP/") ? Int(words[1]) ?? 0 : 0
        let body = Data(buffer[end.upperBound..<end.upperBound + length])
        buffer = Data(buffer[(end.upperBound + length)...])
        return .response(Response(status: status, headers: headers, body: body))
    }

    /// The Authorization line answering a server's challenge.
    static func authorization(challenge: String, method: String, uri: String, user: String, password: String)
        -> String?
    {
        func field(_ name: String) -> String? {
            guard let start = challenge.range(of: "\(name)=\"") else { return nil }
            let rest = challenge[start.upperBound...]
            return rest.firstIndex(of: "\"").map { String(rest[..<$0]) }
        }
        if challenge.hasPrefix("Basic") { return "Basic " + Data("\(user):\(password)".utf8).base64EncodedString() }
        guard challenge.hasPrefix("Digest"), let realm = field("realm"), let nonce = field("nonce") else { return nil }
        // The protocol's own choice of hash.
        func md5(_ text: String) -> String {
            Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let answer = md5("\(md5("\(user):\(realm):\(password)")):\(nonce):\(md5("\(method):\(uri)"))")
        return "Digest username=\"\(user)\", realm=\"\(realm)\", nonce=\"\(nonce)\", uri=\"\(uri)\", response=\"\(answer)\""
    }

    struct Video: Equatable {
        var control: String
        var isH264: Bool
        var parameterSets: [Data]
    }

    /// The video track a session description offers.
    static func video(in description: String) -> Video? {
        var inside = false
        var video = Video(control: "", isH264: false, parameterSets: [])
        var found = false
        for line in description.components(separatedBy: .newlines) {
            if line.hasPrefix("m=") {
                inside = line.hasPrefix("m=video")
                found = found || inside
            }
            guard inside else { continue }
            if line.hasPrefix("a=control:") { video.control = String(line.dropFirst(10)) }
            if line.hasPrefix("a=rtpmap:"), line.uppercased().contains("H264") { video.isH264 = true }
            if let sets = line.range(of: "sprop-parameter-sets=") {
                video.parameterSets = line[sets.upperBound...].prefix { $0 != ";" }.split(separator: ",")
                    .compactMap { Data(base64Encoded: String($0)) }
            }
        }
        return found ? video : nil
    }

    /// Where to set the track up: its own address, or one under the description's.
    static func address(of control: String, under base: String) -> String {
        if control.hasPrefix("rtsp") { return control }
        if control.isEmpty || control == "*" { return base }
        return base.hasSuffix("/") ? base + control : "\(base)/\(control)"
    }

    /// A camera address worth the printer's access code: on the local network, and nowhere else.
    static func localCamera(_ address: String) -> URL? {
        guard let url = URL(string: address), url.scheme == "rtsps", url.user() == nil, let host = url.host() else {
            return nil
        }
        let parts = host.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4, host.split(separator: ".").count == 4 else { return nil }
        let local =
            parts[0] == 10 || parts[0] == 192 && parts[1] == 168 || parts[0] == 172 && (16...31).contains(parts[1])
            || parts[0] == 169 && parts[1] == 254
        return local ? url : nil
    }
}

/// Puts H.264 frames back together from RTP packets.
struct H264Assembler {
    private(set) var sps: Data?
    private(set) var pps: Data?
    private var frame: [Data] = []
    private var fragment: Data?
    private var expected: UInt16?
    /// A lost packet spoils every frame until the next whole picture.
    private var waitingForKey = true

    init(parameterSets: [Data] = []) {
        for set in parameterSets { note(set) }
    }

    private mutating func note(_ unit: Data) {
        switch unit.first.map({ $0 & 0x1F }) {
        case 7: sps = unit
        case 8: pps = unit
        default: break
        }
    }

    private mutating func take(_ unit: Data) {
        guard let type = unit.first.map({ $0 & 0x1F }) else { return }
        if type == 7 || type == 8 { note(unit) } else if type == 1 || type == 5 { frame.append(unit) }
    }

    /// A finished frame's units, when `packet` was its last.
    mutating func add(_ packet: Data) -> (units: [Data], isKey: Bool)? {
        let bytes = [UInt8](packet)
        guard bytes.count > 12, bytes[0] >> 6 == 2 else { return nil }
        let marker = bytes[1] & 0x80 != 0
        let sequence = UInt16(bytes[2]) << 8 | UInt16(bytes[3])
        var start = 12 + Int(bytes[0] & 0x0F) * 4
        if bytes[0] & 0x10 != 0 {
            guard bytes.count >= start + 4 else { return nil }
            start += 4 + (Int(bytes[start + 2]) << 8 | Int(bytes[start + 3])) * 4
        }
        var end = bytes.count
        if bytes[0] & 0x20 != 0 { end -= Int(bytes[end - 1]) }
        guard start < end else { return nil }
        if let expected, sequence != expected {
            frame = []
            fragment = nil
            waitingForKey = true
        }
        expected = sequence &+ 1

        let payload = Array(bytes[start..<end])
        switch payload[0] & 0x1F {
        case 1...23: take(Data(payload))
        case 24:  // several small units in one packet
            var index = 1
            while index + 2 <= payload.count {
                let length = Int(payload[index]) << 8 | Int(payload[index + 1])
                index += 2
                guard length > 0, index + length <= payload.count else { break }
                take(Data(payload[index..<index + length]))
                index += length
            }
        case 28:  // one unit across several packets
            guard payload.count > 2 else { break }
            if payload[1] & 0x80 != 0 { fragment = Data([payload[0] & 0xE0 | payload[1] & 0x1F]) }
            fragment?.append(contentsOf: payload[2...])
            if (fragment?.count ?? 0) > 4_000_000 { fragment = nil }
            if payload[1] & 0x40 != 0, let whole = fragment {
                take(whole)
                fragment = nil
            }
        default: break
        }
        guard marker, !frame.isEmpty else { return nil }
        let units = frame
        frame = []
        let isKey = units.contains { $0.first.map { $0 & 0x1F } == 5 }
        if waitingForKey, !isKey { return nil }
        waitingForKey = false
        return (units, isKey)
    }
}
