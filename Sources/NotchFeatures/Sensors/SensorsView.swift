// SPDX-License-Identifier: MIT
import NotchTheme
import SwiftUI

/// The sensors tab: temperatures at the left, the chip's last minutes in the middle, the fans at
/// the right, and how busy each core is along the foot. Numbers change in place, never slide, so a
/// reading every two seconds stays at the edge of the eye.
struct SensorsView: View {
    let sensors: SensorsFeature

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if sensors.available {
                GeometryReader { space in
                    let now = sensors.snapshot
                    let tall = space.size.height >= 170
                    let wide = space.size.width >= 520
                    VStack(spacing: tall ? 10 : 6) {
                        if tall { header(now, showsTitle: wide || sensors.fanMode != .manual) }
                        if tall, let note = sensors.fanNote {
                            Text(note).themeFont(.body, size: 10.5).foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading).lineLimit(2)
                        }
                        if tall && wide {
                            HStack(alignment: .top, spacing: 16) {
                                temperatures(now).frame(width: 150)
                                graph.frame(maxWidth: .infinity, maxHeight: .infinity)
                                fans(now).frame(width: 178)
                            }
                            .frame(maxHeight: .infinity, alignment: .top)
                            cores(now).frame(height: 30)
                        } else if tall {
                            // A narrower panel: the temperatures across, the fans across beneath.
                            HStack(alignment: .top, spacing: 14) {
                                TemperatureRow(title: "Puce", degrees: now.chip, detail: nil)
                                TemperatureRow(title: "SSD", degrees: now.storage, detail: nil)
                                TemperatureRow(title: "Batterie", degrees: now.battery, detail: nil)
                            }
                            HStack(spacing: 14) { ForEach(now.fans) { FanRow(fan: $0) } }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Spacer(minLength: 0)
                            cores(now).frame(height: 30)
                        } else {
                            // The smallest panel: the three temperatures across, the fans beneath.
                            HStack(alignment: .top, spacing: 14) {
                                TemperatureRow(title: "Puce", degrees: now.chip, detail: nil, bar: false)
                                TemperatureRow(title: "SSD", degrees: now.storage, detail: nil, bar: false)
                                TemperatureRow(title: "Batterie", degrees: now.battery, detail: nil, bar: false)
                            }
                            HStack(spacing: 14) { ForEach(now.fans) { FanRow(fan: $0, compact: true) } }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(tall ? 12 : 10)
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "thermometer.medium.slash").font(.system(size: 20))
                    Text("Aucun capteur lisible sur ce Mac").themeFont(.body, size: 12)
                }
                .foregroundStyle(.themeSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Header

    private func header(_ now: SensorSnapshot, showsTitle: Bool) -> some View {
        HStack(spacing: 8) {
            if showsTitle { Text("Capteurs").themeFont(.display, size: 14, weight: .bold) }
            Spacer(minLength: 0)
            FanControl(sensors: sensors)
            if let watts = now.watts {
                HStack(spacing: 3) {
                    Image(systemName: "bolt.fill").foregroundStyle(.yellow)
                    Text(watts.formatted(.number.precision(.fractionLength(1)))).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("W")
                }
                .themeFont(.body, size: 11, weight: .semibold)
                .foregroundStyle(.themeSecondary)
                .help("Ce que tout le Mac consomme en ce moment")
            }
        }
        .frame(height: 20)
    }

    // MARK: Temperatures

    private func temperatures(_ now: SensorSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            TemperatureRow(title: "Puce", degrees: now.chip, detail: now.chipHottest.map { "max \(Int($0.rounded())) °" })
            TemperatureRow(title: "SSD", degrees: now.storage, detail: nil)
            TemperatureRow(title: "Batterie", degrees: now.battery, detail: nil)
        }
    }

    // MARK: Graph

    private var graph: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Puce, ces trois dernières minutes").themeFont(.body, size: 10, weight: .medium)
                .foregroundStyle(.themeSecondary)
            HistoryGraph(values: sensors.history.compactMap(\.chip), capacity: SensorsFeature.capacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Fans

    private func fans(_ now: SensorSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if now.fans.isEmpty {
                Text("Pas de ventilateur").themeFont(.body, size: 11).foregroundStyle(.themeSecondary)
            }
            ForEach(now.fans) { FanRow(fan: $0) }
        }
    }

    // MARK: Cores

    private func cores(_ now: SensorSnapshot) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Processeur").themeFont(.body, size: 10, weight: .medium).foregroundStyle(.themeSecondary)
                Text(now.processor.formatted(.percent.precision(.fractionLength(0))))
                    .themeFont(.display, size: 15, weight: .bold).monospacedDigit()
                    .contentTransition(.numericText())
            }
            .frame(width: 80, alignment: .leading)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(now.cores.indices, id: \.self) { index in
                    CoreBar(load: now.cores[index])
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: now.cores)
    }
}

/// A temperature's color, from cool green to red, in steps the eye can read.
enum HeatColor {
    static func color(for degrees: Double) -> Color {
        let t = min(max((degrees - 40) / 55, 0), 1)
        return Color(hue: 0.38 * (1 - t), saturation: 0.72, brightness: 0.95)
    }
}

private struct TemperatureRow: View {
    let title: String
    let degrees: Double?
    let detail: String?
    var bar = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).themeFont(.body, size: 10.5, weight: .medium).foregroundStyle(.themeSecondary)
                Spacer(minLength: 0)
                if let detail { Text(detail).themeFont(.body, size: 10).foregroundStyle(.themeSecondary).monospacedDigit() }
            }
            Text(degrees.map { "\(Int($0.rounded())) °" } ?? "—")
                .themeFont(.display, size: 20, weight: .bold)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(degrees.map { AnyShapeStyle(HeatColor.color(for: $0)) } ?? AnyShapeStyle(.themeSecondary))
            if bar { GeometryReader { space in
                let fill = min(max((degrees ?? 0) / 100, 0), 1)
                Capsule().fill(.themeInk.opacity(0.1))
                    .overlay(alignment: .leading) {
                        Capsule().fill(degrees.map { HeatColor.color(for: $0) } ?? .clear)
                            .frame(width: max(space.size.width * fill, fill > 0 ? 4 : 0))
                    }
            }
            .frame(height: 3) }
        }
        .frame(maxWidth: bar ? nil : .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: degrees)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(degrees.map { "\(Int($0.rounded())) degrés" } ?? "inconnu")")
    }
}

/// A fan that turns as fast as the real one, drawn slower than the screen could show it.
private struct FanRow: View {
    let fan: FanReading
    var compact = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            spinner
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(Int(fan.rpm.rounded()).formatted(.number.grouping(.never)))
                        .themeFont(.display, size: 16, weight: .bold).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("tr/min").themeFont(.body, size: 10).foregroundStyle(.themeSecondary)
                }
                if !compact {
                    Capsule().fill(.themeInk.opacity(0.1)).frame(height: 3)
                        .overlay(alignment: .leading) {
                            GeometryReader { space in
                                Capsule().fill(HeatColor.color(for: 40 + fan.load * 45))
                                    .frame(width: max(space.size.width * fan.load, fan.load > 0 ? 4 : 0))
                            }
                        }
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: fan.rpm)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Ventilateur \(fan.id + 1), \(Int(fan.rpm.rounded())) tours par minute")
    }

    private var spinner: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || fan.rpm < 1)) { timeline in
            // Two turns a second at the fan's top speed; the real one is far faster than the screen.
            let top = max(fan.maximum, 1)
            let turns = timeline.date.timeIntervalSinceReferenceDate * 2 * fan.rpm / top
            Image(systemName: "fan.fill")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(.themeInk.opacity(0.85))
                .rotationEffect(.degrees(reduceMotion ? 0 : turns.truncatingRemainder(dividingBy: 1) * 360))
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}

/// One core: a bar that fills with its load.
private struct CoreBar: View {
    let load: Double

    var body: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(.themeInk.opacity(0.1))
            .overlay(alignment: .bottom) {
                GeometryReader { space in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(ThemeStyle.themeAccent)
                        .frame(height: max(space.size.height * min(max(load, 0), 1), load > 0.01 ? 2 : 0))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .frame(maxWidth: 14, maxHeight: .infinity)
    }
}

/// The chip's temperature as a line, with its fill and its latest point, newest at the right.
private struct HistoryGraph: View {
    let values: [Double]
    let capacity: Int

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let low = max(min((values.min() ?? 30) - 4, 40), 20)
            let high = max((values.max() ?? 60) + 6, low + 20)
            let step = size.width / CGFloat(capacity - 1)
            let start = CGFloat(capacity - values.count) * step
            let points = values.enumerated().map { index, value in
                CGPoint(x: start + CGFloat(index) * step, y: size.height * (1 - (value - low) / (high - low)))
            }
            var line = Path()
            line.move(to: points[0])
            for index in 1..<points.count {
                let mid = CGPoint(x: (points[index - 1].x + points[index].x) / 2, y: (points[index - 1].y + points[index].y) / 2)
                line.addQuadCurve(to: mid, control: points[index - 1])
            }
            line.addLine(to: points[points.count - 1])
            let ink = HeatColor.color(for: values.last ?? 40)
            var fill = line
            fill.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
            fill.addLine(to: CGPoint(x: points[0].x, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .linearGradient(
                Gradient(colors: [ink.opacity(0.3), ink.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            let last = points[points.count - 1]
            context.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)), with: .color(ink))
            // The scale, at the left, quietly.
            for (label, value) in [("\(Int(high.rounded())) °", high), ("\(Int(low.rounded())) °", low)] {
                let y = size.height * (1 - (value - low) / (high - low))
                let text = Text(label).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                context.draw(context.resolve(text), at: CGPoint(x: 2, y: min(max(y, 6), size.height - 6)), anchor: .leading)
            }
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.themeInk.opacity(0.05)))
        .overlay {
            if values.count < 2 {
                Text("Lecture en cours…").themeFont(.body, size: 11).foregroundStyle(.themeSecondary)
            }
        }
        .accessibilityHidden(true)
    }
}

/// What can be done to the fans: nothing until the helper is installed, then automatic, the top
/// speed, or a speed of one's own.
private struct FanControl: View {
    let sensors: SensorsFeature

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var highlight

    var body: some View {
        Group {
            switch sensors.helper {
            case .unknown: EmptyView()
            case .missing: chip("Piloter les ventilateurs", "fan", sensors.installHelper)
                .help("Installe un petit programme d'assistance, avec ton mot de passe, pour imposer une vitesse aux ventilateurs.")
            case .outdated: chip("Mettre à jour le pilotage", "arrow.triangle.2.circlepath", sensors.installHelper)
            case .working:
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("En attente du mot de passe…").themeFont(.body, size: 10.5).foregroundStyle(.themeSecondary)
                }
            case .ready: controls
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: sensors.helper)
    }

    private func chip(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        ShelfChip(symbol: symbol, title: title, perform: action)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if sensors.fanMode == .manual {
                HStack(spacing: 5) {
                    Slider(
                        value: Binding(get: { sensors.manualPercent }, set: { sensors.setManual($0) }),
                        in: 0...100
                    )
                    .controlSize(.mini).frame(width: 86)
                    Text("\(Int(sensors.manualPercent.rounded())) %").themeFont(.body, size: 10.5, weight: .semibold)
                        .monospacedDigit().frame(width: 32, alignment: .trailing)
                }
                .transition(.opacity)
            }
            HStack(spacing: 2) {
                segment("Auto", .auto, sensors.chooseAuto)
                segment("Max", .maximum, sensors.chooseMaximum)
                segment("Manuel", .manual, sensors.chooseManual)
            }
            .padding(2)
            .background(Capsule().fill(.themeInk.opacity(0.1)))
            .contextMenu {
                Button("Retirer le pilotage des ventilateurs…", action: sensors.removeHelper)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: sensors.fanMode)
    }

    private func segment(_ title: String, _ mode: SensorsFeature.FanMode, _ action: @escaping () -> Void) -> some View {
        let on = sensors.fanMode == mode
        return Button(action: action) {
            Text(title).themeFont(.body, size: 10.5, weight: .semibold)
                .padding(.horizontal, 9).frame(height: 20)
                .foregroundStyle(on ? ThemeStyle.themeOnAccent : .themeInk.opacity(0.75))
                .background {
                    if on {
                        Capsule().fill(mode == .auto ? AnyShapeStyle(ThemeStyle.themeAccent) : AnyShapeStyle(Color.orange))
                            .matchedGeometryEffect(id: "fan-mode", in: highlight)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PlayerPressStyle(diameter: 0))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
