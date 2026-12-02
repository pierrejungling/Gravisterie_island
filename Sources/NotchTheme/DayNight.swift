// SPDX-License-Identifier: MIT
import Foundation

/// Day or night by the sun over Spa, as La Gravisterie's app decides it (`theme.service.ts`).
public enum DayNight {
    private static let latitude = 50.492
    private static let longitude = 5.864
    private static let day: TimeInterval = 86_400

    /// Sunrise and sunset for the day `date` falls in.
    static func sun(on date: Date) -> (rise: Date, set: Date) {
        let radians = Double.pi / 180
        let days = (date.timeIntervalSince1970 / day).rounded(.down) + 2_440_588 - 2_451_545
        let j = days - longitude / 360
        let m = (357.5291 + 0.98560028 * j).truncatingRemainder(dividingBy: 360) * radians
        let center = 1.9148 * sin(m) + 0.02 * sin(2 * m) + 0.0003 * sin(3 * m)
        let lambda = (m / radians + center + 180 + 102.9372).truncatingRemainder(dividingBy: 360) * radians
        let noon = 2_451_545 + j + 0.0053 * sin(m) - 0.0069 * sin(2 * lambda)
        let declination = asin(sin(lambda) * sin(23.4397 * radians))
        let cosine =
            (sin(-0.833 * radians) - sin(latitude * radians) * sin(declination))
            / (cos(latitude * radians) * cos(declination))
        let angle = acos(max(-1, min(1, cosine))) / radians
        let date = { (julian: Double) in Date(timeIntervalSince1970: (julian - 2_440_587.5) * day) }
        return (date(noon - angle / 360), date(noon + angle / 360))
    }

    /// The next sunrise or sunset after `now`: when it is, and whether it's a sunrise.
    public static func next(after now: Date = .now) -> (time: Date, rises: Bool) {
        let events = (-1...2).flatMap { offset -> [(time: Date, rises: Bool)] in
            let (rise, set) = sun(on: now.addingTimeInterval(Double(offset) * day))
            return [(rise, true), (set, false)]
        }
        return events.filter { $0.time > now }.min { $0.time < $1.time } ?? (now.addingTimeInterval(day), true)
    }

    /// Whether the last sunrise or sunset before `now` was a sunrise.
    public static func isDay(at now: Date = .now) -> Bool {
        let events = (-1...2).flatMap { offset -> [(time: Date, rises: Bool)] in
            let (rise, set) = sun(on: now.addingTimeInterval(Double(offset) * day))
            return [(rise, true), (set, false)]
        }
        return events.filter { $0.time <= now }.max { $0.time < $1.time }?.rises ?? true
    }
}
