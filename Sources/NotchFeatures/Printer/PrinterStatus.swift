// SPDX-License-Identifier: MIT
import Foundation
import NotchCore

/// What the printer last said. It often sends only what changed, so each report is laid over the
/// ones before.
struct PrinterStatus: Equatable {
    enum Stage: Equatable {
        case unknown, idle, preparing, printing, paused, finished, failed

        /// A job is on the plate.
        var isBusy: Bool { self == .preparing || self == .printing || self == .paused }

        var title: String {
            switch self {
            case .unknown: "En attente de l'imprimante"
            case .idle: "Au repos"
            case .preparing: "Préparation"
            case .printing: "Impression en cours"
            case .paused: "En pause"
            case .finished: "Terminée"
            case .failed: "Échec"
            }
        }
    }

    struct Heat: Equatable {
        var now: Int
        var target: Int
    }

    struct Spool: Equatable, Identifiable {
        var unit: Int
        var slot: Int
        var type = ""
        /// "RRGGBBAA".
        var color = ""
        /// Percent left, when the spool's tag says.
        var remaining: Int?
        var id: Int { unit * 16 + slot }
    }

    var stage = Stage.unknown
    var percent = 0
    var minutesLeft: Int?
    /// When the job should end, from the minutes left at the time they were heard.
    var end: Date?
    var file = ""
    var layer = 0
    var layers = 0
    /// By the printer's own numbering: 0 is the right nozzle on a two-nozzle machine, 1 the left.
    var nozzles: [Int: Heat] = [:]
    var bed: Heat?
    var chamber: Heat?
    var spools: [Spool] = []
    /// The spools feeding a nozzle right now.
    var feeding: Set<Int> = []
    /// Where the camera streams on the local network; "disable" while its live view is off.
    var cameraAddress: String?
    /// The printer's address on its network, as it reports it.
    var localIP: String?
    /// What the printer says it's doing within the job, by Bambu's numbers.
    var step: Int?
    /// How much of the file has arrived while the job is being prepared.
    var download: Int?
    var slicing = false

    /// The job is waiting for its file.
    var isDownloading: Bool { stage == .preparing && !slicing && download.map { $0 > 0 && $0 < 100 } == true }

    /// The status as Bambu's apps word it: the stage, or what the printer is busy with inside it.
    var word: String {
        switch stage {
        case .preparing:
            if slicing { return "Tranchage" }
            if isDownloading { return "Téléchargement" }
            return step.flatMap(Self.task) ?? "Préparation"
        case .printing: return step.flatMap(Self.task) ?? "Impression"
        case .paused: return step.flatMap(Self.pauseReason) ?? "En pause"
        case .finished: return "Terminée"
        case .failed: return "Échec"
        case .idle: return "Au repos"
        case .unknown: return "En attente"
        }
    }

    // The numbers follow ha-bambulab's list of Bambu's print stages.
    static func task(_ step: Int) -> String? {
        switch step {
        case 1, 40, 47, 48: "Nivelage"
        case 2, 54: "Chauffe plateau"
        case 7, 64: "Chauffe buse"
        case 49, 58, 63: "Chauffe enceinte"
        case 4: "Changement filament"
        case 22: "Retrait filament"
        case 24: "Chargement filament"
        case 13, 70: "Prise d'origine"
        case 14: "Nettoyage buse"
        case 3, 8, 12, 18, 19, 25, 36...39, 43, 46, 51, 53, 56, 60, 61, 65: "Calibrage"
        case 9, 10, 11, 15, 41, 42, 44, 45, 52, 55, 57, 72, 73: "Vérification"
        case 29, 50, 69: "Refroidissement"
        default: nil
        }
    }

    static func pauseReason(_ step: Int) -> String? {
        switch step {
        case 6: "Filament épuisé"
        case 17: "Capot ouvert"
        case 20, 21, 28: "Souci de température"
        case 26: "AMS déconnecté"
        case 32, 35: "Buse encrassée"
        case 33: "Souci de coupe"
        case 34: "Première couche"
        case 23: "Pas moteur sauté"
        case 27: "Ventilateur lent"
        default: nil
        }
    }

    /// Where to ask for the camera: the address the printer gives, else the usual one at its own
    /// IP, since some firmware names none, or still says "disable" after the live view is turned on.
    var camera: URL? {
        cameraAddress.flatMap(RTSP.localCamera)
            ?? localIP.flatMap { RTSP.localCamera("rtsps://\($0):322/streaming/live/1") }
    }
    /// A machine that sent its temperatures in the newer shape: the older keys are then ignored.
    private var packedNozzles = false
    private var packedBed = false

    /// Lays one report over the status. Returns false for a message that isn't about the print.
    @discardableResult
    mutating func apply(_ data: Data, at now: Date = .now) -> Bool {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let print = json["print"] as? [String: Any]
        else { return false }
        func int(_ value: Any?) -> Int? {
            (value as? NSNumber)?.intValue ?? (value as? String).flatMap(Double.init).map { Int($0) }
        }
        func path(_ keys: String...) -> Any? {
            keys.reduce(print as Any?) { ($0 as? [String: Any])?[$1] }
        }
        /// Newer firmware packs both in one number: the target high, the reading low.
        func unpack(_ value: Int) -> Heat { Heat(now: value & 0xFFFF, target: value >> 16 & 0xFFFF) }
        func plain(_ heat: Heat?, _ reading: String, _ target: String) -> Heat? {
            guard print[reading] != nil || print[target] != nil else { return heat }
            return Heat(now: int(print[reading]) ?? heat?.now ?? 0, target: int(print[target]) ?? heat?.target ?? 0)
        }

        if let value = int(print["stg_cur"]) { step = value }
        if let value = int(print["gcode_file_prepare_percent"]) { download = value }
        if let state = print["gcode_state"] as? String {
            slicing = state.uppercased() == "SLICING"
            stage =
                switch state.uppercased() {
                case "IDLE": .idle
                case "PREPARE", "SLICING", "INIT": .preparing
                case "RUNNING": .printing
                case "PAUSE": .paused
                case "FINISH": .finished
                case "FAILED": .failed
                default: stage
                }
        }
        if let value = int(print["mc_percent"]) { percent = min(max(value, 0), 100) }
        if let minutes = int(print["mc_remaining_time"]) {
            if minutes != minutesLeft || end == nil { end = now.addingTimeInterval(Double(minutes) * 60) }
            minutesLeft = minutes
        }
        if let name = print["subtask_name"] as? String, !name.isEmpty { file = name }
        if file.isEmpty, let name = print["gcode_file"] as? String { file = URL(filePath: name).lastPathComponent }
        if let value = int(print["layer_num"]) { layer = value }
        if let value = int(print["total_layer_num"]) { layers = value }

        if let extruders = path("device", "extruder", "info") as? [[String: Any]] {
            for entry in extruders {
                guard let id = int(entry["id"]), id == 0 || id == 1, let temp = int(entry["temp"]) else { continue }
                packedNozzles = true
                nozzles[id] = unpack(temp)
            }
        }
        if !packedNozzles, let heat = plain(nozzles[0], "nozzle_temper", "nozzle_target_temper") { nozzles[0] = heat }
        if let temp = int(path("device", "bed", "info", "temp")) {
            packedBed = true
            bed = unpack(temp)
        } else if !packedBed {
            bed = plain(bed, "bed_temper", "bed_target_temper")
        }
        if let temp = int(path("device", "ctc", "info", "temp")) {
            chamber = unpack(temp)
        } else if chamber == nil, let value = int(print["chamber_temper"]) {
            chamber = Heat(now: value, target: 0)
        }

        if let address = path("ipcam", "rtsp_url") as? String { cameraAddress = address }
        if let networks = path("net", "info") as? [[String: Any]] {
            // One number per network, the first part of the address in its lowest byte.
            if let ip = networks.compactMap({ int($0["ip"]) }).first(where: { $0 != 0 }) {
                localIP = [0, 8, 16, 24].map { String(ip >> $0 & 0xFF) }.joined(separator: ".")
            }
        }
        if let extruders = path("device", "extruder", "info") as? [[String: Any]] {
            // "snow" names the slot loaded in a nozzle: the unit above, the slot in the low byte.
            let loaded = extruders.compactMap { int($0["snow"]) }.filter { $0 >> 8 < 128 }
            if !loaded.isEmpty { feeding = Set(loaded.map { ($0 >> 8) * 16 + ($0 & 0xFF) }) }
        } else if let tray = int(path("ams", "tray_now")), tray < 254 {
            feeding = [tray / 4 * 16 + tray % 4]
        }

        if let units = path("ams", "ams") as? [[String: Any]] {
            for unit in units {
                guard let unitID = int(unit["id"]), let trays = unit["tray"] as? [[String: Any]] else { continue }
                for tray in trays {
                    guard let slot = int(tray["id"]) else { continue }
                    let key = unitID * 16 + slot
                    // A slot that says nothing but its number is empty.
                    if Set(tray.keys).isSubset(of: ["id", "state"]) {
                        spools.removeAll { $0.id == key }
                        continue
                    }
                    var spool = spools.first { $0.id == key } ?? Spool(unit: unitID, slot: slot)
                    if let type = tray["tray_type"] as? String { spool.type = type }
                    if let color = tray["tray_color"] as? String { spool.color = color }
                    if let remain = int(tray["remain"]) { spool.remaining = remain >= 0 ? remain : nil }
                    spools.removeAll { $0.id == key }
                    spools.append(spool)
                }
            }
            spools.sort { $0.id < $1.id }
        }
        return true
    }

    /// "1 h 05" or "12 min".
    static func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(String(format: "%02d", minutes % 60))"
    }

    /// "21:42", with the day when it isn't today.
    static func clock(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        let time = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        if calendar.isDate(date, inSameDayAs: now) { return time }
        return "\(date.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "fr_BE")))) \(time)"
    }

    /// What the closed notch keeps showing while a job runs; nil otherwise.
    var ongoing: Activity? { stage.isBusy ? pill : nil }

    /// The job as the closed notch draws it: its status, the time left, the progress.
    var pill: Activity {
        let done = isDownloading ? download ?? 0 : stage == .finished ? 100 : percent
        let symbol =
            switch stage {
            case .finished: "checkmark"
            case .failed: "exclamationmark"
            case .paused: "pause.fill"
            default: "printer.fill"
            }
        return Activity(
            feature: .printer, symbol: symbol, title: "\(done) %", level: Double(done) / 100, duration: .seconds(6),
            detail: stage.isBusy && !isDownloading ? minutesLeft.flatMap { $0 > 0 ? Self.duration($0) : nil } : nil,
            caption: word)
    }

    /// The live activity a change is worth, when there's one.
    func announcement(since old: Stage) -> Activity? {
        Self.news(from: old, to: stage) == nil ? nil : pill
    }

    /// The word for a change worth a live activity, between two things the printer said.
    static func news(from old: Stage, to new: Stage) -> String? {
        guard old != .unknown, old != new else { return nil }
        return switch new {
        case .finished: "Terminée"
        case .failed: "Échec"
        case .paused: "En pause"
        case .printing where old == .idle || old == .finished || old == .failed: "Lancée"
        default: nil
        }
    }
}
