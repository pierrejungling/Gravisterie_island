// SPDX-License-Identifier: MIT
import Foundation
import NotchCore
import Testing

@testable import NotchFeatures

@MainActor
struct AlarmTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Brussels")!
        return calendar
    }

    private static func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        Self.calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test func aSingleAlarmRingsAtTheNextTimeItIsThatTime() {
        let alarm = AlarmEntry(hour: 7, minute: 30)
        #expect(alarm.nextFire(after: Self.date(1, 6, 0), calendar: Self.calendar) == Self.date(1, 7, 30))
        #expect(alarm.nextFire(after: Self.date(1, 7, 30), calendar: Self.calendar) == Self.date(2, 7, 30), "strictly after")
        #expect(alarm.nextFire(after: Self.date(1, 9, 0), calendar: Self.calendar) == Self.date(2, 7, 30))
    }

    @Test func aRepeatingAlarmSkipsTheDaysItDoesNotCover() {
        // December 1st, 2026 is a Tuesday (weekday 3). Monday to Friday is 2...6.
        let weekdays = AlarmEntry(hour: 7, minute: 0, days: [2, 3, 4, 5, 6])
        #expect(weekdays.nextFire(after: Self.date(4, 8, 0), calendar: Self.calendar) == Self.date(7, 7, 0), "Friday evening, so Monday")
        let weekend = AlarmEntry(hour: 9, minute: 0, days: [1, 7])
        #expect(weekend.nextFire(after: Self.date(1, 8, 0), calendar: Self.calendar) == Self.date(5, 9, 0), "Saturday")
    }

    @Test func aSwitchedOffAlarmNeverRings() {
        var alarm = AlarmEntry(hour: 7, minute: 30)
        alarm.enabled = false
        #expect(alarm.nextFire(after: .now) == nil)
    }

    @Test func alarmsAreKeptAndKeptInOrder() {
        let defaults = UserDefaults(suiteName: "alarm-tests-\(UUID().uuidString)")!
        let timer = TimerFeature(defaults: defaults)
        timer.addAlarm(hour: 22, minute: 15)
        timer.addAlarm(hour: 7, minute: 30, days: [2])
        #expect(timer.alarms.map(\.timeText) == ["07:30", "22:15"])
        let reopened = TimerFeature(defaults: defaults)
        #expect(reopened.alarms == timer.alarms, "they survive a relaunch")
        #expect(reopened.nextAlarm() != nil)
        reopened.removeAlarm(reopened.alarms[0].id)
        #expect(reopened.alarms.count == 1)
    }

    @Test func aSingleAlarmSwitchesItselfOffAfterRinging() throws {
        let timer = TimerFeature(defaults: UserDefaults(suiteName: "alarm-tests-\(UUID().uuidString)")!)
        var announced: [Activity] = []
        timer.onActivity = { announced.append($0) }
        timer.addAlarm(hour: 7, minute: 30)
        let due = try #require(timer.nextAlarm()?.at)
        timer.alarmsRing(at: due)
        #expect(timer.alarms.first?.enabled == false)
        #expect(announced.count == 1 && announced[0].symbol == "alarm.fill")
    }

    @Test func theLastCountdownIsRemembered() {
        let defaults = UserDefaults(suiteName: "alarm-tests-\(UUID().uuidString)")!
        let timer = TimerFeature(defaults: defaults)
        #expect(timer.lastDuration == 300)
        timer.start(754)
        #expect(TimerFeature(defaults: defaults).lastDuration == 754)
    }
}
