// SPDX-License-Identifier: MIT
import Foundation
import Testing

@testable import NotchTheme

struct DayNightTests {
    private func at(_ text: String) throws -> Date {
        try Date(text, strategy: .iso8601)
    }

    @Test(arguments: [
        ("2026-12-01T06:00:00Z", false), ("2026-12-01T12:00:00Z", true), ("2026-12-01T17:00:00Z", false),
        ("2026-06-21T19:00:00Z", true), ("2026-06-21T22:00:00Z", false), ("2026-06-21T04:30:00Z", true),
    ])
    func followsTheSunOverSpa(time: String, day: Bool) throws {
        #expect(DayNight.isDay(at: try at(time)) == day)
    }

    @Test func theNextChangeIsTheNextSunriseOrSunset() throws {
        let noon = try at("2026-12-01T12:00:00Z")
        let sunset = DayNight.next(after: noon)
        #expect(!sunset.rises && sunset.time > noon && sunset.time < noon.addingTimeInterval(6 * 3600))
        #expect(!DayNight.isDay(at: sunset.time.addingTimeInterval(1)) && DayNight.isDay(at: sunset.time.addingTimeInterval(-1)))
        let night = try at("2026-12-01T22:00:00Z")
        let sunrise = DayNight.next(after: night)
        #expect(sunrise.rises && sunrise.time > night && sunrise.time < night.addingTimeInterval(12 * 3600))
    }
}
