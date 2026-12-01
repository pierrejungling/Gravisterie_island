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
        #expect(PrinterStatus.news(from: .printing, to: .finished) == "Terminée")
        #expect(PrinterStatus.news(from: .idle, to: .printing) == "Lancée")
        #expect(PrinterStatus.news(from: .paused, to: .printing) == nil)
        var status = PrinterStatus()
        #expect(status.ongoing == nil)
        status.apply(report(#"{"gcode_state":"PAUSE","mc_percent":12}"#))
        #expect(status.ongoing?.title == "12 %" && status.ongoing?.caption == "En pause" && status.ongoing?.level == 0.12)
        #expect(status.announcement(since: .printing)?.symbol == "pause.fill")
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

struct PrinterCameraTests {
    @Test func theAccessCodeOnlyGoesToTheLocalNetwork() {
        #expect(RTSP.localCamera("rtsps://192.168.1.20:322/streaming/live/1") != nil)
        for bad in [
            "disable", "rtsps://example.org/x", "rtsps://8.8.8.8:322/x", "rtsp://192.168.1.20/x",
            "rtsps://192.168.1.20.example.org/x", "rtsps://a:b@192.168.1.20/x",
        ] {
            #expect(RTSP.localCamera(bad) == nil, "\(bad)")
        }
    }

    @Test func thePrintersOwnAddressStandsInForTheCamera() {
        var status = PrinterStatus()
        status.apply(Data(#"{"print":{"ipcam":{"rtsp_url":"disable"},"net":{"info":[{"ip":0},{"ip":335653056}]}}}"#.utf8))
        #expect(status.localIP == "192.168.1.20")
        #expect(status.camera?.absoluteString == "rtsps://192.168.1.20:322/streaming/live/1")
        status.apply(Data(#"{"print":{"ipcam":{"rtsp_url":"rtsps://192.168.1.21:322/streaming/live/1"}}}"#.utf8))
        #expect(status.camera?.host() == "192.168.1.21")
    }

    @Test func repliesAndFramesShareTheStream() throws {
        var buffer = Data(
            "RTSP/1.0 401 Unauthorized\r\nWWW-Authenticate: Digest realm=\"r\", nonce=\"n\"\r\nWWW-Authenticate: Basic realm=\"r\"\r\n\r\n"
                .utf8)
        buffer += Data([0x24, 0, 0, 3, 1, 2, 3])
        guard case .response(let reply)? = try RTSP.next(in: &buffer) else { return #expect(Bool(false)) }
        #expect(reply.status == 401 && reply.headers["www-authenticate"]?.hasPrefix("Digest") == true)
        #expect(try RTSP.next(in: &buffer) == .video(channel: 0, packet: Data([1, 2, 3])))
        let line = try #require(
            RTSP.authorization(
                challenge: reply.headers["www-authenticate"]!, method: "DESCRIBE", uri: "u", user: "bblp",
                password: "secret"))
        #expect(line.hasPrefix("Digest username=\"bblp\"") && !line.contains("secret"))
    }

    @Test func theDescriptionNamesTheVideoTrack() throws {
        let sdp = "v=0\r\nm=video 0 RTP/AVP 96\r\na=rtpmap:96 H264/90000\r\na=fmtp:96 packetization-mode=1;sprop-parameter-sets=Z0IAHg==,aM4G4g==\r\na=control:track1\r\n"
        let video = try #require(RTSP.video(in: sdp))
        #expect(video.isH264 && video.control == "track1" && video.parameterSets.count == 2)
        #expect(RTSP.address(of: "track1", under: "rtsps://h/live/") == "rtsps://h/live/track1")
    }

    @Test func framesAreRebuiltAndALossWaitsForAWholePicture() {
        func packet(_ sequence: UInt8, marker: Bool, _ payload: [UInt8]) -> Data {
            Data([0x80, marker ? 0xE0 : 0x60, 0, sequence, 0, 0, 0, 0, 0, 0, 0, 1] + payload)
        }
        var assembler = H264Assembler()
        #expect(assembler.add(packet(1, marker: true, [0x41, 9])) == nil, "nothing before a whole picture")
        // A whole picture in two fragments.
        #expect(assembler.add(packet(2, marker: false, [0x7C, 0x85, 1, 2])) == nil)
        let key = assembler.add(packet(3, marker: true, [0x7C, 0x45, 3]))
        #expect(key?.isKey == true && key?.units == [Data([0x65, 1, 2, 3])])
        #expect(assembler.add(packet(4, marker: true, [0x41, 9]))?.isKey == false)
        #expect(assembler.add(packet(9, marker: true, [0x41, 9])) == nil, "a gap")
    }
}

@MainActor
struct PrinterPillTests {
    @Test func aRunningPrintIsHandedToTheClosedNotchAndTakenBackWhenItEnds() throws {
        let defaults = try #require(UserDefaults(suiteName: "printer-\(UUID())"))
        let printer = PrinterFeature(sessions: BambuSessionStore(load: { nil }, save: { _ in }), defaults: defaults)
        var pill: Activity?
        printer.onOngoing = { pill = $0 }
        printer.show(
            account: .init(email: "a@example.org", token: "t", username: "u_1"),
            device: .init(id: "X", name: "Test", model: "X2D", online: true), cover: nil)
        printer.receive(Data(#"{"print":{"gcode_state":"PREPARE","mc_percent":0}}"#.utf8))
        #expect(pill?.caption == "Préparation")
        printer.receive(Data(#"{"print":{"gcode_state":"RUNNING","mc_percent":3,"mc_remaining_time":300}}"#.utf8))
        #expect(pill?.title == "3 %" && pill?.detail?.hasPrefix("5 h 00 · fin ") == true && pill?.caption == "Impression")
        printer.receive(Data(#"{"print":{"gcode_state":"FINISH","mc_percent":100}}"#.utf8))
        #expect(pill?.caption == "Terminée" && pill?.symbol == "checkmark", "the result stays for a while")
        printer.receive(Data(#"{"print":{"gcode_state":"IDLE"}}"#.utf8))
        #expect(pill == nil)
    }
}

struct PrinterWordTests {
    @Test func theStatusFollowsWhatThePrinterIsDoing() {
        var status = PrinterStatus()
        func say(_ print: String) -> String {
            status.apply(Data(#"{"print":\#(print)}"#.utf8))
            return status.word
        }
        #expect(say(#"{"gcode_state":"PREPARE","gcode_file_prepare_percent":"40","stg_cur":-1}"#) == "Téléchargement")
        #expect(status.pill.title == "40 %" && status.pill.detail == nil)
        #expect(say(#"{"gcode_file_prepare_percent":"100","stg_cur":2}"#) == "Chauffe du plateau")
        #expect(say(#"{"gcode_state":"RUNNING","stg_cur":14}"#) == "Nettoyage de la buse")
        #expect(say(#"{"stg_cur":1}"#) == "Nivelage du plateau")
        #expect(say(#"{"stg_cur":8}"#) == "Étalonnage extrusion")
        #expect(say(#"{"stg_cur":255}"#) == "Impression")
        #expect(say(#"{"stg_cur":4}"#) == "Changement de filament")
        #expect(say(#"{"gcode_state":"PAUSE","stg_cur":6}"#) == "Filament épuisé")
        #expect(say(#"{"gcode_state":"FAILED"}"#) == "Échec")
        #expect(status.pill.symbol == "exclamationmark" && status.ongoing == nil)
    }
}

@MainActor
struct PrinterNextJobTests {
    @Test func aNewPrintTakesOverFromTheLastResultFromItsDownloadOn() throws {
        let defaults = try #require(UserDefaults(suiteName: "printer-\(UUID())"))
        let printer = PrinterFeature(sessions: BambuSessionStore(load: { nil }, save: { _ in }), defaults: defaults)
        #expect(printer.lingerMinutes == 5)
        var pill: Activity?
        printer.onOngoing = { pill = $0 }
        printer.show(
            account: .init(email: "a@example.org", token: "t", username: "u_1"),
            device: .init(id: "X", name: "Test", model: "X2D", online: true), cover: nil)
        func say(_ print: String) { printer.receive(Data(#"{"print":\#(print)}"#.utf8)) }
        say(#"{"gcode_state":"RUNNING","mc_percent":99,"mc_remaining_time":1,"gcode_file_prepare_percent":"100"}"#)
        say(#"{"gcode_state":"FINISH","mc_percent":100}"#)
        #expect(pill?.caption == "Terminée")
        // The next file starts arriving before any new state.
        say(#"{"gcode_file_prepare_percent":"7"}"#)
        #expect(pill?.caption == "Téléchargement" && pill?.title == "7 %" && pill?.detail == nil)
        say(#"{"gcode_state":"RUNNING","stg_cur":14}"#)
        #expect(pill?.caption == "Nettoyage de la buse" && pill?.title == "0 %")
        say(#"{"gcode_state":"FAILED"}"#)
        #expect(pill?.caption == "Échec")
        printer.lingerMinutes = 0
        #expect(pill == nil)
    }
}
