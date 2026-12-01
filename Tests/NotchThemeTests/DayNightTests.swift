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

}
