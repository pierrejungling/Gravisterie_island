// SPDX-License-Identifier: MIT
import Foundation
import SwiftUI

/// What a temperature is the temperature of.
enum SensorKind: String, CaseIterable, Identifiable, Sendable {
    case chip, storage, battery

    /// What the Sensors tab shows. The processor and the graphics chip sit together on one die, so the
    /// chip has one temperature.
    static let shown: [SensorKind] = allCases

    var id: Self { self }

    var title: String {
        switch self {
        case .chip: "Puce"
        case .storage: "SSD"
        case .battery: "Batterie"
        }
    }

    /// For a tight row of choices.
    var shortTitle: String { self == .battery ? "Batt." : title }

    /// Where each zone after the first begins, in degrees: sustained, high, critical. Indicative
    /// guides for a Mac laptop, not figures from Apple: the chip slows itself near 100 °, a battery
    /// is happiest below 35 ° and a drive below about 55 °.
    var limits: [Double] {
        switch self {
        case .chip: [60, 80, 95]
        case .storage: [55, 70, 80]
        case .battery: [35, 40, 45]
        }
    }

    /// Where the scale starts, in degrees: below this everything is the coolest green.
    var floor: Double {
        switch self {
        case .chip: 40
        case .storage: 30
        case .battery: 25
        }
    }

    /// Where the scale ends: the critical limit and a little past.
    var ceiling: Double { limits[2] + 5 }

    /// A reading's color, sliding from green through yellow and orange to red. The slide is spread
    /// so each zone takes a third of it: green up to the first limit's neighborhood, red at the last.
    func color(for degrees: Double) -> Color {
        let points = [floor] + limits
        let t: Double
        if degrees <= points[0] {
            t = 0
        } else if degrees >= points[3] {
            t = 1
        } else {
            var index = 0
            while index < 2, degrees >= points[index + 1] { index += 1 }
            let span = points[index + 1] - points[index]
            t = (Double(index) + (degrees - points[index]) / span) / 3
        }
        return Color(hue: 0.38 * (1 - t), saturation: 0.72, brightness: 0.95)
    }

    /// The scale as a gradient from `floor` to `ceiling`, for the legend and the graph's backdrop.
    var gradient: Gradient {
        let steps = 24
        return Gradient(
            stops: (0...steps).map { step in
                let fraction = Double(step) / Double(steps)
                return .init(color: color(for: floor + (ceiling - floor) * fraction), location: fraction)
            })
    }

    /// A degree in the middle of a zone, to draw its color.
    func middle(of zone: HeatZone) -> Double {
        let points = [floor] + limits
        switch zone {
        case .normal: return (points[0] + points[1]) / 2
        case .sustained: return (points[1] + points[2]) / 2
        case .high: return (points[2] + points[3]) / 2
        case .critical: return points[3]
        }
    }

    /// A degree's place along the scale, from 0 to 1.
    func fraction(of degrees: Double) -> Double { min(max((degrees - floor) / (ceiling - floor), 0), 1) }

    func value(in snapshot: SensorSnapshot) -> Double? {
        switch self {
        case .chip: snapshot.chip
        case .storage: snapshot.storage
        case .battery: snapshot.battery
        }
    }

    func zone(of degrees: Double) -> HeatZone {
        let passed = limits.filter { degrees >= $0 }.count
        return HeatZone(rawValue: passed) ?? .critical
    }

    /// The lowest and highest degrees the zone covers, for the lexicon.
    func range(of zone: HeatZone) -> String {
        let l = limits.map { Int($0) }
        switch zone {
        case .normal: return "moins de \(l[0]) °"
        case .sustained: return "\(l[0]) à \(l[1]) °"
        case .high: return "\(l[1]) à \(l[2]) °"
        case .critical: return "\(l[2]) ° et plus"
        }
    }

    /// What it means, in a few words.
    func meaning(of zone: HeatZone) -> String {
        switch (self, zone) {
        case (.chip, .normal): "Repos ou usage courant. Ventilateurs au minimum ou à l'arrêt."
        case (.chip, .sustained): "Charge soutenue : vidéo, jeu, compilation. Les ventilateurs accélèrent. Normal."
        case (.chip, .high): "Très sollicitée. Refroidissement à fond ; le Mac peut commencer à ralentir."
        case (.chip, .critical): "Limite. Le Mac se bride pour se protéger. À éviter longtemps."
        case (.storage, .normal): "Température courante d'un SSD."
        case (.storage, .sustained): "Gros transferts de fichiers. Normal, brièvement."
        case (.storage, .high): "Chaud : le SSD risque de ralentir."
        case (.storage, .critical): "Trop chaud : il se bride."
        case (.battery, .normal): "Idéal pour la durée de vie de la batterie."
        case (.battery, .sustained): "Tiède : charge rapide ou usage soutenu. Acceptable."
        case (.battery, .high): "Chaude : évite de la charger ou de la solliciter."
        case (.battery, .critical): "Trop chaude : la charge peut s'arrêter. Débranche et laisse refroidir."
        }
    }
}

/// How hot, in four steps: each has one color wherever in its range a reading falls, so a color
/// that changes always means a step was crossed.
enum HeatZone: Int, CaseIterable, Sendable {
    case normal, sustained, high, critical

    var title: String {
        switch self {
        case .normal: "Normal"
        case .sustained: "Soutenu"
        case .high: "Élevé"
        case .critical: "Critique"
        }
    }

    var color: Color {
        switch self {
        case .normal: Color(hue: 0.37, saturation: 0.70, brightness: 0.92)
        case .sustained: Color(hue: 0.14, saturation: 0.80, brightness: 1.0)
        case .high: Color(hue: 0.07, saturation: 0.85, brightness: 1.0)
        case .critical: Color(hue: 0.99, saturation: 0.75, brightness: 1.0)
        }
    }
}

/// How busy a processor, a graphics chip or the memory is, in four steps with their words.
enum LoadScale {
    /// Where each step after the first begins, as a fraction.
    static let limits: [Double] = [0.5, 0.75, 0.9]

    static func zone(of load: Double) -> HeatZone {
        HeatZone(rawValue: limits.filter { load >= $0 }.count) ?? .critical
    }

    /// "moins de 50 %", "50 à 75 %"...
    static func range(of zone: HeatZone) -> String {
        let l = limits.map { Int($0 * 100) }
        switch zone {
        case .normal: return "moins de \(l[0]) %"
        case .sustained: return "\(l[0]) à \(l[1]) %"
        case .high: return "\(l[1]) à \(l[2]) %"
        case .critical: return "\(l[2]) % et plus"
        }
    }

    static func color(of load: Double) -> Color {
        // A zone's own color, in the middle of its steps.
        zone(of: load).loadColor
    }
}

extension HeatZone {
    var loadColor: Color {
        switch self {
        case .normal: Color(hue: 0.37, saturation: 0.70, brightness: 0.92)
        case .sustained: Color(hue: 0.14, saturation: 0.80, brightness: 1.0)
        case .high: Color(hue: 0.07, saturation: 0.85, brightness: 1.0)
        case .critical: Color(hue: 0.99, saturation: 0.75, brightness: 1.0)
        }
    }
}

/// How far back the graph looks.
enum SensorRange: String, CaseIterable, Identifiable, Sendable {
    case minutes3, minutes15, hour1, hours6

    var id: Self { self }

    var title: String {
        switch self {
        case .minutes3: "3 min"
        case .minutes15: "15 min"
        case .hour1: "1 h"
        case .hours6: "6 h"
        }
    }

    var duration: TimeInterval {
        switch self {
        case .minutes3: 180
        case .minutes15: 900
        case .hour1: 3600
        case .hours6: 21600
        }
    }

    var shortTitle: String {
        switch self {
        case .minutes3: "3m"
        case .minutes15: "15m"
        case .hour1: "1h"
        case .hours6: "6h"
        }
    }

    /// The label of the graph's far end.
    var startLabel: String { "il y a \(title)" }
}

enum SensorGraphScale {
    /// Round bounds for the graph's vertical axis around the data, in steps of ten degrees: always
    /// wide enough to read, never a flat line.
    static func bounds(_ values: [Double]) -> (low: Double, high: Double) {
        guard let low = values.min(), let high = values.max() else { return (20, 80) }
        var bottom = (max(low - 4, 0) / 10).rounded(.down) * 10
        var top = ((high + 4) / 10).rounded(.up) * 10
        if top - bottom < 30 {
            let extra = 30 - (top - bottom)
            top += (extra / 2 / 10).rounded(.up) * 10
            bottom = max(0, bottom - (extra / 2 / 10).rounded(.down) * 10)
            if top - bottom < 30 { top = bottom + 30 }
        }
        return (bottom, top)
    }

    /// The ticks to label: every ten degrees, or twenty when the span is wide.
    static func ticks(low: Double, high: Double) -> [Double] {
        let step = high - low > 60 ? 20.0 : 10.0
        return stride(from: (low / step).rounded(.up) * step, through: high, by: step).map { $0 }
    }
}
