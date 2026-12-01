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
