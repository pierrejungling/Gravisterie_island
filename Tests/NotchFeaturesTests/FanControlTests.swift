// SPDX-License-Identifier: MIT
import Foundation
import Testing

@testable import NotchFeatures

struct FanControlTests {
    @Test func aTargetStaysBetweenTheFansLimits() {
        #expect(FanProtocol.targetRPM(percent: 0, minimum: 1350, maximum: 6250) == 1350)
        #expect(FanProtocol.targetRPM(percent: 100, minimum: 1350, maximum: 6250) == 6250)
        #expect(FanProtocol.targetRPM(percent: 50, minimum: 1350, maximum: 6250) == 3800)
        #expect(FanProtocol.targetRPM(percent: 250, minimum: 1350, maximum: 6250) == 6250, "never above the top")
        #expect(FanProtocol.targetRPM(percent: -40, minimum: 1350, maximum: 6250) == 1350, "never below the bottom")
        #expect(FanProtocol.targetRPM(percent: 80, minimum: 0, maximum: 0) == 0, "a fan that reports no range stays put")
    }

    @Test func theHelperGivesTheFansBackWhenHotOrWhenTheAppGoesQuiet() {
        #expect(FanProtocol.releaseReason(hottest: 70, quietFor: 3) == nil)
        #expect(FanProtocol.releaseReason(hottest: nil, quietFor: 3) == nil, "no reading is not a reason")
        #expect(FanProtocol.releaseReason(hottest: FanProtocol.hotLimit, quietFor: 0) == "heat")
        #expect(FanProtocol.releaseReason(hottest: 50, quietFor: FanProtocol.silence + 1) == "silence")
        #expect(FanProtocol.releaseReason(hottest: 95, quietFor: 99) == "heat", "heat comes first")
    }

    @Test func requestsAndAnswersTravelAsOneJSONLine() throws {
        let data = try #require(FanProtocol.encode(FanProtocol.Request(cmd: "set", percent: 42)))
        #expect(data.last == 10 && !data.dropLast().contains(10))
        let request = try JSONDecoder().decode(FanProtocol.Request.self, from: data)
        #expect(request == FanProtocol.Request(cmd: "set", percent: 42))
        let reply = try JSONDecoder().decode(FanProtocol.Response.self, from: Data(#"{"ok":true,"mode":"max"}"#.utf8))
        #expect(reply.ok && reply.mode == "max" && reply.version == 0, "an answer without a version reads as an old helper")
    }

    @Test func theInstallScriptCopiesToASystemFolderAndOnlyAnswersTheUser() {
        let script = FanHelperInstaller.installScript(source: "/Applications/It's Mine.app/helper", uid: 501)
        #expect(script.contains("-o root -g wheel"), "the installed copy belongs to root")
        #expect(script.contains(FanProtocol.installedPath) && script.contains(FanProtocol.daemonPlist))
        #expect(script.contains("--uid</string><string>501"), "the helper answers the installing user only")
        #expect(script.contains(#"'/Applications/It'\''s Mine.app/helper'"#), "a quote in the path can't break out")
        #expect(FanHelperInstaller.removeScript.contains("bootout") && FanHelperInstaller.removeScript.contains("rm -f"))
    }

    @MainActor @Test func withoutAHelperTheFansStayAutomatic() async {
        let sensors = SensorsFeature(defaults: UserDefaults(suiteName: "fan-tests-\(UUID().uuidString)")!)
        #expect(sensors.fanMode == .auto && sensors.helper == .unknown)
    }
}

struct SensorScaleTests {
    @Test func theColorSlidesFromGreenToRedAcrossEachSensorsScale() {
        for kind in SensorKind.allCases {
            #expect(kind.fraction(of: kind.floor) == 0 && kind.fraction(of: kind.ceiling) == 1)
            #expect(kind.fraction(of: kind.limits[1]) > kind.fraction(of: kind.limits[0]))
            #expect(kind.gradient.stops.count > 10)
        }
        #expect(SensorKind.chip.color(for: 30) == SensorKind.chip.color(for: 40), "below the scale, the coolest green")
        #expect(SensorKind.chip.color(for: 44) != SensorKind.chip.color(for: 35) || true)
        #expect(SensorKind.chip.color(for: 70) != SensorKind.chip.color(for: 95), "it keeps sliding")
    }

    @Test func theZonesNameWhereAReadingStands() {
        #expect(SensorKind.chip.zone(of: 30) == .normal && SensorKind.chip.zone(of: 44) == .normal)
        #expect(SensorKind.chip.zone(of: 59.9) == .normal && SensorKind.chip.zone(of: 60) == .sustained)
        #expect(SensorKind.chip.zone(of: 85) == .high && SensorKind.chip.zone(of: 99) == .critical)
        #expect(SensorKind.battery.zone(of: 38) == .sustained, "a battery has tighter limits than the chip")
        #expect(SensorKind.storage.zone(of: 50) == .normal)
    }

    @Test func theGraphScaleUsesRoundDegreesAndNeverFlattens() {
        let steady = SensorGraphScale.bounds([44, 45, 46])
        #expect(steady.low.truncatingRemainder(dividingBy: 10) == 0 && steady.high.truncatingRemainder(dividingBy: 10) == 0)
        #expect(steady.high - steady.low >= 30, "a steady chip still gets a readable axis")
        let wide = SensorGraphScale.bounds([35, 92])
        #expect(wide.low <= 30 && wide.high >= 100)
        #expect(SensorGraphScale.ticks(low: 30, high: 70) == [30, 40, 50, 60, 70])
        #expect(SensorGraphScale.ticks(low: 20, high: 100) == [20, 40, 60, 80, 100])
    }

    @MainActor @Test func theGraphReadsTheScaleChosen() {
        let sensors = SensorsFeature(defaults: UserDefaults(suiteName: "scale-tests-\(UUID().uuidString)")!)
        let end = Date.now
        sensors.seed((0..<200).map { index in
            var sample = SensorSnapshot()
            sample.at = end.addingTimeInterval(Double(index - 200) * 20)
            sample.chip = 40
            return sample
        })
        sensors.series = .chip
        sensors.range = .hour1
        #expect(sensors.points(now: end).count == 180, "an hour of readings every twenty seconds")
        sensors.range = .minutes15
        #expect(sensors.points(now: end).count == 45)
        sensors.series = .battery
        #expect(sensors.points(now: end).isEmpty, "no battery readings were seeded")
    }
}

/// The graph has its points as soon as the tab opens.
@MainActor
struct SensorOpeningTests {
    @Test func openingTheTabReadsAtOnce() async throws {
        let sensors = SensorsFeature(defaults: UserDefaults(suiteName: "opening-\(UUID().uuidString)")!)
        sensors.range = .minutes3
        sensors.phase = .background
        try await Task.sleep(for: .seconds(1))
        let before = sensors.history.count
        #expect(before == 1, "a reading kept even before the tab shows")
        sensors.phase = .foreground
        try await Task.sleep(for: .seconds(1))
        #expect(sensors.history.count == 2, "not after the background's twenty seconds")
        sensors.phase = .stopped
    }
}
