// SPDX-License-Identifier: MIT
import Foundation

/// What the app and its fan helper say to each other, one JSON line each way over a local socket.
/// The helper is a small program that runs with administrator rights, because a Mac only lets such a
/// program change a fan. This file is compiled into both sides, so they can't drift apart.
enum FanProtocol {
    /// Bumped whenever the helper's behavior changes; the app offers to update an older helper.
    static let version = 1
    static let label = "be.gravisterie.island.fan-helper"
    static let socketPath = "/var/run/be.gravisterie.island.fan.sock"
    static let installedPath = "/Library/PrivilegedHelperTools/\(label)"
    static let daemonPlist = "/Library/LaunchDaemons/\(label).plist"
    /// With no word from the app for this long, the helper gives the fans back to the system.
    static let silence: TimeInterval = 20
    /// Above this temperature (degrees, the hottest part of the chip) the helper gives the fans back.
    static let hotLimit = 90.0
    /// How a fan's target is set: its fraction between its slowest and fastest speeds.
    static let maxLine = 4096

    struct Request: Codable, Equatable {
        /// "status", "auto", "max" or "set" (with `percent`).
        var cmd: String
        var percent: Double?
    }

    struct Response: Codable, Equatable {
        var ok: Bool
        var version = FanProtocol.version
        /// "auto", "manual" or "max".
        var mode = "auto"
        var percent: Double?
        /// Set when the helper gave the fans back by itself: "heat" or "silence".
        var released: String?
        var message: String?

        init(ok: Bool, message: String? = nil) {
            self.ok = ok
            self.message = message
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            ok = try values.decode(Bool.self, forKey: .ok)
            version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 0
            mode = try values.decodeIfPresent(String.self, forKey: .mode) ?? "auto"
            percent = try values.decodeIfPresent(Double.self, forKey: .percent)
            released = try values.decodeIfPresent(String.self, forKey: .released)
            message = try values.decodeIfPresent(String.self, forKey: .message)
        }
    }

    /// A fan's target speed for a fraction of its range, kept between its limits.
    static func targetRPM(percent: Double, minimum: Double, maximum: Double) -> Double {
        guard maximum > minimum else { return minimum }
        let fraction = min(max(percent, 0), 100) / 100
        return (minimum + (maximum - minimum) * fraction).rounded()
    }

    /// Whether a manual speed must end: the chip too hot, or the app gone quiet.
    static func releaseReason(hottest: Double?, quietFor: TimeInterval) -> String? {
        if let hottest, hottest >= hotLimit { return "heat" }
        if quietFor > silence { return "silence" }
        return nil
    }

    static func encode<T: Encodable>(_ value: T) -> Data? {
        guard var data = try? JSONEncoder().encode(value) else { return nil }
        data.append(10)
        return data
    }
}
