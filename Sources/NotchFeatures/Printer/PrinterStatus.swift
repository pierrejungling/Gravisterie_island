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

    // The numbers follow ha-bambulab's list of Bambu's print stages. 0, and numbers it doesn't
    // name, leave the job's own status.
    private static let tasks: [Int: String] = [
        1: "Nivelage du plateau", 2: "Chauffe du plateau", 3: "Calibrage vibrations",
        4: "Changement de filament", 7: "Chauffe de la buse", 8: "Étalonnage extrusion", 9: "Scan du plateau",
        10: "Contrôle 1re couche", 11: "Lecture du plateau", 12: "Calibrage Micro Lidar", 13: "Prise d'origine",
        14: "Nettoyage de la buse", 15: "Contrôle température", 18: "Calibrage Micro Lidar",
        19: "Étalonnage du débit", 22: "Retrait du filament", 24: "Chargement du filament",
        25: "Calibrage moteurs", 29: "Refroidissement enceinte", 31: "Test bruit moteurs",
        36: "Contrôle de précision", 37: "Calibrage de précision", 38: "Contrôle de précision",
        39: "Calibrage des buses", 40: "Nivelage à chaud", 41: "Contrôle fixation", 42: "Contrôle porte et capot",
        43: "Calibrage laser", 44: "Contrôle plateforme", 45: "Contrôle caméra", 46: "Calibrage caméra",
        47: "Nivelage, phase 1", 48: "Nivelage, phase 2", 49: "Chauffe de l'enceinte",
        50: "Refroidissement plateau", 51: "Lignes de calibrage", 52: "Contrôle du matériau",
        53: "Calibrage caméra", 54: "Attente du plateau", 55: "Contrôle du matériau", 56: "Calibrage du cutter",
        57: "Mesure de surface", 58: "Préchauffage", 59: "Origine porte-lame", 60: "Calibrage caméra",
        61: "Calibrage porte-lame", 62: "Test de la tête", 63: "Équilibrage enceinte",
        64: "Préparation de la buse", 65: "Calibrage anti-amas", 66: "Purification de l'air",
        67: "Mesure axe rotatif", 68: "Vers la purge", 69: "Refroidissement buse", 70: "Centrage de la tête",
        71: "Réglage des arcs", 72: "Détection de la tête", 73: "Alignement du plateau",
    ]
    private static let pauses: [Int: String] = [
        6: "Filament épuisé", 17: "Capot avant tombé", 20: "Défaut temp. buse", 21: "Défaut temp. plateau",
        23: "Pas moteur sauté", 26: "AMS déconnecté", 27: "Ventilateur trop lent", 28: "Défaut temp. enceinte",
        32: "Buse recouverte", 33: "Défaut coupe-filament", 34: "Défaut 1re couche", 35: "Buse bouchée",
    ]

    static func task(_ step: Int) -> String? { tasks[step] }
    static func pauseReason(_ step: Int) -> String? { pauses[step] }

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

        let before = stage
        let arriving = int(print["gcode_file_prepare_percent"])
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
        } else if !stage.isBusy, stage != .unknown, let arriving, arriving > 0, arriving < 100, arriving != download {
            // A file starts arriving before the printer says it's preparing.
            stage = .preparing
        }
        // A new job starts clean: the last one's figures aren't its own.
        if stage.isBusy, [.idle, .finished, .failed].contains(before) {
            percent = 0
            minutesLeft = nil
            end = nil
            layer = 0
            layers = 0
            step = nil
            download = nil
            file = ""
        }
        if let value = int(print["stg_cur"]) { step = value }
        if let arriving { download = arriving }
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

    /// "3 h 08 · fin 21:42": the time left and when that ends.
    private var timing: String? {
        guard stage.isBusy, !isDownloading, let minutesLeft, minutesLeft > 0 else { return nil }
        let left = Self.duration(minutesLeft)
        // Within a day the hour says enough; further off, the day is named too.
        return end.map { "\(left) · fin \(Self.clock($0, now: minutesLeft < 24 * 60 ? $0 : .now))" } ?? left
    }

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
            detail: timing,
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
