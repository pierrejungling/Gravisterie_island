// SPDX-License-Identifier: MIT
import Foundation
import Testing

@testable import NotchCore
@testable import NotchFeatures

struct PrinterStatusTests {
    private func report(_ print: String) -> Data { Data(#"{"print":\#(print)}"#.utf8) }

    @Test func reportsAreLaidOverOneAnother() {
        var status = PrinterStatus()
        let now = Date(timeIntervalSince1970: 1_000_000)
        let all = status.apply(
            report(
                #"{"gcode_state":"RUNNING","mc_percent":42,"mc_remaining_time":65,"subtask_name":"Sous-verre","layer_num":10,"total_layer_num":200,"nozzle_temper":219.6,"nozzle_target_temper":220,"bed_temper":60,"bed_target_temper":60,"ams":{"ams":[{"id":"0","tray":[{"id":"0","tray_type":"PLA","tray_color":"FF6A4DFF","remain":80},{"id":"1"}]}]}}"#
            ), at: now)
        #expect(all && status.stage == .printing && status.percent == 42 && status.file == "Sous-verre")
        #expect(status.end == now.addingTimeInterval(3900) && status.nozzles[0]?.target == 220)
        #expect(status.spools.map(\.type) == ["PLA"] && status.spools[0].remaining == 80)
        status.apply(report(#"{"mc_percent":43,"ams":{"ams":[{"id":"0","tray":[{"id":"0","remain":79}]}]}}"#), at: now)
        #expect(status.percent == 43 && status.stage == .printing && status.spools[0].type == "PLA")
        #expect(status.spools[0].remaining == 79)
        let other = status.apply(Data(#"{"info":{"command":"get_version"}}"#.utf8))
        let garbage = status.apply(Data("pas du json".utf8))
        #expect(!other && !garbage)
    }

    @Test func twoNozzleMachinesPackTheirTemperatures() {
        var status = PrinterStatus()
        let packed = { (now: Int, target: Int) in target << 16 | now }
        status.apply(
            report(
                #"{"nozzle_temper":25,"device":{"extruder":{"info":[{"id":0,"temp":\#(packed(31, 0))},{"id":1,"temp":\#(packed(219, 220))}]},"bed":{"info":{"temp":\#(packed(59, 60))}},"ctc":{"info":{"temp":38}}}}"#
            ))
        #expect(status.nozzles[0] == .init(now: 31, target: 0) && status.nozzles[1] == .init(now: 219, target: 220))
        #expect(status.bed == .init(now: 59, target: 60) && status.chamber?.now == 38)
        // The older single keys follow whichever nozzle is working: they must not overwrite.
        status.apply(report(#"{"nozzle_temper":220,"bed_temper":1}"#))
        #expect(status.nozzles[0]?.now == 31 && status.bed?.now == 59)
    }

    @Test func newsAndThePill() {
        #expect(PrinterStatus.news(from: .unknown, to: .finished) == nil, "what was already so isn't news")
        #expect(PrinterStatus.news(from: .printing, to: .finished) == "Impression terminée")
        #expect(PrinterStatus.news(from: .idle, to: .printing) == "Impression lancée")
        #expect(PrinterStatus.news(from: .paused, to: .printing) == nil)
        var status = PrinterStatus()
        #expect(status.pill == nil)
        status.apply(report(#"{"gcode_state":"PAUSE","mc_percent":12}"#))
        #expect(status.pill == "En pause · 12 %")
        #expect(PrinterStatus.duration(65) == "1 h 05" && PrinterStatus.duration(9) == "9 min")
    }
}

struct PrinterLinkTests {
    @Test func packetsAreReadWholeAndInPieces() throws {
        let payload = Data(repeating: 7, count: 300)
        let sent = MQTT.publish("device/abc/report", payload)
        var buffer = Data(sent.prefix(5))
        #expect(try MQTT.next(in: &buffer) == nil)
        buffer += sent.dropFirst(5)
        buffer += Data([0x20, 2, 0, 5])
        #expect(try MQTT.next(in: &buffer) == .message(topic: "device/abc/report", payload: payload))
        #expect(try MQTT.next(in: &buffer) == .connected(code: 5))
        #expect(try MQTT.next(in: &buffer) == nil && buffer.isEmpty)
        var endless = Data([0x30, 0xFF, 0xFF, 0xFF, 0xFF, 1])
        #expect(throws: (any Error).self) { try MQTT.next(in: &endless) }
    }

    @Test func theConnectPacketFollowsTheStandard() {
        let packet = MQTT.connect(client: "c", user: "u", password: "p", keepAlive: 60)
        #expect(Array(packet) == [0x10, 19, 0, 4, 77, 81, 84, 84, 4, 0xC2, 0, 60, 0, 1, 99, 0, 1, 117, 0, 1, 112])
    }

    @Test func theAccountNameIsReadFromTheToken() {
        let payload = Data(#"{"username":"u_42"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        #expect(BambuCloud.username(inToken: "a.\(payload).c") == "u_42")
        #expect(BambuCloud.username(inToken: "opaque") == nil)
    }
}
