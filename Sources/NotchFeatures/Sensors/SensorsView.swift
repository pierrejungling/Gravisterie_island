// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// The sensors tab: temperatures at the left, the chip's last minutes in the middle, the fans at
/// the right, and how busy each core is along the foot. Numbers change in place, never slide, so a
/// reading every two seconds stays at the edge of the eye.
struct SensorsView: View {
    let sensors: SensorsFeature

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var guide: Bool
    @State private var apps: Bool
    @State private var hoveredCore: Int?

    /// Which rows of the hardware page start open, for snapshots.
    private let opened: Set<String>

    init(
        sensors: SensorsFeature, guide: Bool = false, apps: Bool = false, hovering: Int? = nil,
        opened: Set<String> = ["CPU"]
    ) {
        self.opened = opened
        self.sensors = sensors
        _guide = State(initialValue: guide)
        _apps = State(initialValue: apps)
        _hoveredCore = State(initialValue: hovering)
    }

    var body: some View {
        Group {
            if guide {
                SensorGuide(sensors: sensors) { guide = false }.transition(.opacity)
            } else if apps {
                AppLoadPage(sensors: sensors, opened: opened) { apps = false }.transition(.opacity)
            } else if sensors.available {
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
                                ForEach(SensorKind.shown) { TemperatureRow(kind: $0, degrees: $0.value(in: now), detail: nil) }
                            }
                            HStack(spacing: 14) { ForEach(now.fans) { FanRow(fan: $0) } }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Spacer(minLength: 0)
                            cores(now).frame(height: 30)
                        } else {
                            // The smallest panel: the three temperatures across, the fans beneath.
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(SensorKind.shown) {
                                    TemperatureRow(kind: $0, degrees: $0.value(in: now), detail: nil, bar: false)
                                }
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
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: guide)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: apps)
        // The applications behind the load are read while the tab is on screen, for the hardware page and
        // for what a core says when the pointer rests on it.
        .onAppear { sensors.watchesApps = true }
        .onDisappear { sensors.watchesApps = false }
    }

    // MARK: Header

    private func header(_ now: SensorSnapshot, showsTitle: Bool) -> some View {
        HStack(spacing: 8) {
            if showsTitle { Text("Capteurs").themeFont(.display, size: 14, weight: .bold) }
            Spacer(minLength: 0)
            FanControl(sensors: sensors)
            appsButton(labelled: showsTitle)
            ShelfIconButton(symbol: "questionmark.circle", label: "Légende et repères") { guide = true }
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

    /// The way to the hardware page, in words where there is room.
    private func appsButton(labelled: Bool) -> some View {
        Button { apps = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "list.bullet.rectangle").font(.system(size: 10.5, weight: .semibold))
                if labelled { Text("Apps").themeFont(.body, size: 11, weight: .semibold) }
            }
            .padding(.horizontal, labelled ? 9 : 7).frame(height: 22)
            .foregroundStyle(.themeInk)
            .background(Capsule().fill(.themeInk.opacity(0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(PlayerPressStyle(diameter: 0))
        .help("Matériel : charge du processeur et du GPU par application, et mémoire")
        .accessibilityLabel("Matériel et applications")
    }

    // MARK: Temperatures

    private func temperatures(_ now: SensorSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(SensorKind.shown) { kind in
                TemperatureRow(
                    kind: kind, degrees: kind.value(in: now),
                    detail: kind == .chip ? now.chipHottest.map { "max \(Int($0.rounded())) °" } : nil)
            }
        }
    }

    // MARK: Graph

    private var graph: some View { SensorGraphPanel(sensors: sensors) }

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
        let kinds = sensors.coreKinds
        return HStack(alignment: .bottom, spacing: 10) {
            Button { apps = true } label: {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 2) {
                        Text("Processeur")
                        Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold))
                    }
                    .themeFont(.body, size: 10, weight: .medium).foregroundStyle(.themeSecondary)
                    Text(now.processor.formatted(.percent.precision(.fractionLength(0))))
                        .themeFont(.display, size: 15, weight: .bold).monospacedDigit()
                        .contentTransition(.numericText())
                }
                .frame(width: 80, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Voir la charge par application")
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(now.cores.indices, id: \.self) { index in
                    // A little more room where one kind of core gives way to the next.
                    if index > 0, index < kinds.count, kinds[index].kind != kinds[index - 1].kind {
                        Color.clear.frame(width: 5)
                    }
                    CoreBar(load: now.cores[index])
                        .onHover { inside in
                            if inside { hoveredCore = index } else if hoveredCore == index { hoveredCore = nil }
                        }
                        .accessibilityLabel(coreName(index))
                        .accessibilityValue(now.cores[index].formatted(.percent.precision(.fractionLength(0))))
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("GPU").themeFont(.body, size: 10, weight: .medium).foregroundStyle(.themeSecondary)
                Text((now.gpuLoad ?? 0).formatted(.percent.precision(.fractionLength(0))))
                    .themeFont(.display, size: 15, weight: .bold).monospacedDigit()
                    .contentTransition(.numericText())
            }
            .frame(width: 52, alignment: .leading)
            CoreBar(load: now.gpuLoad ?? 0, tint: .orange).frame(width: 14)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: now.cores)
        .overlay(alignment: .top) {
            if let core = hoveredCore, core < now.cores.count {
                CoreCard(title: coreName(core), load: now.cores[core], role: coreRole(core))
                // Zero tall and bottom aligned: the card stands on the row's top edge, growing upward.
                .fixedSize()
                .frame(height: 0, alignment: .bottom)
                .offset(y: -6)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoveredCore)
    }

    /// What this kind of core is for, and how many of them there are.
    private func coreRole(_ index: Int) -> String {
        guard index < sensors.coreKinds.count else { return "" }
        let kind = sensors.coreKinds[index].kind
        let same = sensors.coreKinds.filter { $0.kind == kind }
        let family = "\(same.count) cœurs « \(kind) » (n° \((same.first?.index ?? 0) + 1) à \((same.last?.index ?? 0) + 1))."
        let job: String
        switch kind {
        case "Super": job = "Les plus rapides : ils prennent les tâches lourdes et immédiates (compilation, vidéo, jeux)."
        case "Performance": job = "Puissants : ils portent le travail soutenu et les tâches de fond qui comptent."
        case "Efficacité": job = "Économes : ils gèrent les petites tâches de fond pour ménager la batterie."
        default: job = "Un cœur du processeur."
        }
        return job + " " + family
    }

    /// "Cœur 13 · Super".
    private func coreName(_ index: Int) -> String {
        let kind = index < sensors.coreKinds.count ? sensors.coreKinds[index].kind : nil
        return "Cœur \(index + 1)" + (kind.map { " · \($0)" } ?? "")
    }
}

/// What rests on a core under the pointer: which one it is, how busy, and what that kind of core is for.
private struct CoreCard: View {
    let title: String
    let load: Double
    let role: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title).themeFont(.body, size: 11.5, weight: .bold)
                Spacer(minLength: 6)
                Text(load.formatted(.percent.precision(.fractionLength(0)))).themeFont(.body, size: 11.5, weight: .semibold)
                    .monospacedDigit()
            }
            Text(role).themeFont(.body, size: 10.5).foregroundStyle(.themeSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(9)
        .frame(width: 220)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.92)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
    }
}

private struct TemperatureRow: View {
    let kind: SensorKind
    let degrees: Double?
    let detail: String?
    var bar = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var zone: HeatZone? { degrees.map(kind.zone(of:)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(kind.title).themeFont(.body, size: 10.5, weight: .medium).foregroundStyle(.themeSecondary)
                Spacer(minLength: 0)
                if let zone {
                    Text(zone.title).themeFont(.body, size: 10, weight: .semibold)
                        .foregroundStyle(degrees.map(kind.color(for:)) ?? .secondary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(degrees.map { "\(Int($0.rounded())) °" } ?? "—")
                    .themeFont(.display, size: 20, weight: .bold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(degrees.map { AnyShapeStyle(kind.color(for: $0)) } ?? AnyShapeStyle(.themeSecondary))
                if let detail {
                    Text(detail).themeFont(.body, size: 10).foregroundStyle(.themeSecondary).monospacedDigit()
                }
            }
            if bar {
                GeometryReader { space in
                    let fill = min(max((degrees ?? 0) / 100, 0), 1)
                    Capsule().fill(.themeInk.opacity(0.1))
                        .overlay(alignment: .leading) {
                            Capsule().fill(degrees.map(kind.color(for:)) ?? .clear)
                                .frame(width: max(space.size.width * fill, fill > 0 ? 4 : 0))
                        }
                }
                .frame(height: 3)
            }
        }
        .frame(maxWidth: bar ? nil : .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: degrees)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(kind.title), \(degrees.map { "\(Int($0.rounded())) degrés, \(kind.zone(of: $0).title)" } ?? "inconnu")")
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
                                Capsule().fill(SensorKind.chip.color(for: 40 + fan.load * 50))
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
    var tint: Color?

    var body: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(.themeInk.opacity(0.1))
            .overlay(alignment: .bottom) {
                GeometryReader { space in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(ThemeStyle.themeAccent))
                        .frame(height: max(space.size.height * min(max(load, 0), 1), load > 0.01 ? 2 : 0))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .frame(maxWidth: 14, maxHeight: .infinity)
    }
}

/// The chosen sensor's temperature over the chosen time: the zones as faint bands behind it, the
/// line drawn in each reading's own color, newest at the right, the scale in round degrees.
private struct SensorGraphPanel: View {
    let sensors: SensorsFeature

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Picker2(items: SensorKind.shown, selection: Binding(get: { sensors.series }, set: { sensors.series = $0 }), title: \.shortTitle)
                Spacer(minLength: 0)
                Picker2(items: SensorRange.allCases, selection: Binding(get: { sensors.range }, set: { sensors.range = $0 }), title: \.shortTitle)
            }
            TimelineView(.periodic(from: .now, by: 2)) { timeline in
                GraphCanvas(
                    points: sensors.points(now: timeline.date), kind: sensors.series, range: sensors.range,
                    now: timeline.date)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A small row of choices, one lit.
private struct Picker2<Item: Hashable & Identifiable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: KeyPath<Item, String>

    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 1) {
            ForEach(items) { item in
                let on = item == selection
                Button { selection = item } label: {
                    Text(item[keyPath: title]).themeFont(.body, size: 10, weight: .semibold).fixedSize()
                        .padding(.horizontal, 6).frame(height: 18)
                        .foregroundStyle(on ? ThemeStyle.themeOnAccent : .themeInk.opacity(0.7))
                        .background {
                            if on {
                                Capsule().fill(ThemeStyle.themeAccent)
                                    .matchedGeometryEffect(id: "pick", in: highlight)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(PlayerPressStyle(diameter: 0))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(1.5)
        .background(Capsule().fill(.themeInk.opacity(0.1)))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selection)
    }
}

private struct GraphCanvas: View {
    let points: [(at: Date, degrees: Double)]
    let kind: SensorKind
    let range: SensorRange
    let now: Date

    var body: some View {
        Canvas { context, size in
            let left: CGFloat = 26
            let plot = CGRect(x: left, y: 2, width: max(size.width - left - 4, 1), height: max(size.height - 16, 1))
            let (low, high) = SensorGraphScale.bounds(points.map(\.degrees) + [kind.limits[0]].filter { _ in points.isEmpty })
            func y(_ degrees: Double) -> CGFloat { plot.maxY - plot.height * (degrees - low) / (high - low) }
            // The scale itself as a faint backdrop: each height is the color a reading there takes.
            let top = y(min(kind.ceiling, high)), bottom = y(max(kind.floor, low))
            if bottom > top {
                context.fill(
                    Path(CGRect(x: plot.minX, y: top, width: plot.width, height: bottom - top)),
                    with: .linearGradient(
                        Gradient(colors: [kind.color(for: min(kind.ceiling, high)).opacity(0.13), kind.color(for: max(kind.floor, low)).opacity(0.13)]),
                        startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bottom)))
            }
            // The limits between the zones, dashed.
            for limit in kind.limits where limit > low && limit < high {
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: y(limit)))
                line.addLine(to: CGPoint(x: plot.maxX, y: y(limit)))
                context.stroke(line, with: .color(kind.color(for: limit).opacity(0.45)), style: StrokeStyle(lineWidth: 0.7, dash: [3, 3]))
            }
            // Round degrees, and the start and end of the time.
            for tick in SensorGraphScale.ticks(low: low, high: high) {
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: y(tick)))
                line.addLine(to: CGPoint(x: plot.maxX, y: y(tick)))
                context.stroke(line, with: .color(.white.opacity(0.08)), lineWidth: 0.5)
                context.draw(
                    context.resolve(Text("\(Int(tick)) °").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)),
                    at: CGPoint(x: plot.minX - 4, y: y(tick)), anchor: .trailing)
            }
            context.draw(
                context.resolve(Text(range.startLabel).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)),
                at: CGPoint(x: plot.minX, y: size.height - 1), anchor: .bottomLeading)
            context.draw(
                context.resolve(Text("maintenant").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)),
                at: CGPoint(x: plot.maxX, y: size.height - 1), anchor: .bottomTrailing)
            guard points.count > 1 else { return }
            let start = now.addingTimeInterval(-range.duration)
            let coords = points.map {
                CGPoint(x: plot.minX + plot.width * CGFloat($0.at.timeIntervalSince(start) / range.duration), y: y($0.degrees))
            }
            // The line in each stretch's zone color; a long silence (sleep) leaves a gap.
            let gap = max(range.duration / 20, 60)
            for index in 1..<coords.count {
                guard points[index].at.timeIntervalSince(points[index - 1].at) < gap else { continue }
                var segment = Path()
                segment.move(to: coords[index - 1])
                segment.addLine(to: coords[index])
                context.stroke(segment, with: .color(kind.color(for: points[index].degrees)), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            }
            if let last = coords.last, let degrees = points.last?.degrees {
                context.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)), with: .color(kind.color(for: degrees)))
            }
        }
        .overlay {
            if points.count < 2 {
                Text("Lecture en cours…").themeFont(.body, size: 11).foregroundStyle(.themeSecondary)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The legend: what each color means, and what is normal for each sensor.
private struct SensorGuide: View {
    let sensors: SensorsFeature
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(action: close) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                        Text("Capteurs").themeFont(.body, size: 11, weight: .semibold)
                    }
                    .foregroundStyle(.themeSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlayerPressStyle(diameter: 0))
                Spacer()
                Text("Légende").themeFont(.display, size: 14, weight: .bold)
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(
                        "La couleur glisse du vert au rouge à mesure que ça chauffe. Chaque capteur a sa propre échelle, ci-dessous. Les repères sont indicatifs pour un Mac portable, pas des chiffres d'Apple."
                    )
                    .themeFont(.body, size: 10.5).foregroundStyle(.themeSecondary)
                    ForEach(SensorKind.shown) { kind in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(kind.title).themeFont(.body, size: 11.5, weight: .bold)
                            ScaleBar(kind: kind)
                            ForEach(HeatZone.allCases, id: \.self) { zone in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle().fill(kind.color(for: kind.middle(of: zone))).frame(width: 7, height: 7).padding(.top, 4)
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 6) {
                                            Text(zone.title).themeFont(.body, size: 10.5, weight: .semibold)
                                                .foregroundStyle(kind.color(for: kind.middle(of: zone)))
                                            Text(kind.range(of: zone)).themeFont(.body, size: 10.5, weight: .medium)
                                                .foregroundStyle(.themeSecondary).monospacedDigit()
                                        }
                                        Text(kind.meaning(of: zone)).themeFont(.body, size: 10.5)
                                            .foregroundStyle(.themeInk.opacity(0.85))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Ventilateurs").themeFont(.body, size: 11.5, weight: .bold)
                        Text(fanLine).themeFont(.body, size: 10.5).foregroundStyle(.themeInk.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Puissance et processeur").themeFont(.body, size: 11.5, weight: .bold)
                        Text(
                            "Les watts sont ce que consomme tout le Mac, écran compris : quelques watts au repos, plus de 40 en charge lourde. Chaque barre du processeur est un cœur ; plus elle est haute, plus il travaille."
                        )
                        .themeFont(.body, size: 10.5).foregroundStyle(.themeInk.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
        }
        .padding(12)
    }

    private var fanLine: String {
        let fans = sensors.snapshot.fans
        let range = fans.first.map { "Sur ton Mac, de \(Int($0.minimum)) à \(Int($0.maximum)) tr/min. " } ?? ""
        return range
            + "Ils tournent doucement ou s'arrêtent au repos et accélèrent quand la puce chauffe. La barre sous chaque ventilateur montre où il en est entre son minimum et son maximum."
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

/// A sensor's color scale: the gradient, with the degrees where each zone begins marked under it.
private struct ScaleBar: View {
    let kind: SensorKind

    var body: some View {
        VStack(spacing: 2) {
            Capsule().fill(LinearGradient(gradient: kind.gradient, startPoint: .leading, endPoint: .trailing))
                .frame(height: 8)
            GeometryReader { space in
                let marks = [kind.floor] + kind.limits
                ForEach(marks.indices, id: \.self) { index in
                    let x = space.size.width * kind.fraction(of: marks[index])
                    Text("\(Int(marks[index])) °").themeFont(.body, size: 9.5, weight: .medium)
                        .foregroundStyle(.themeSecondary).monospacedDigit().fixedSize()
                        .position(x: min(max(x, 12), space.size.width - 12), y: 6)
                }
            }
            .frame(height: 12)
        }
        .accessibilityHidden(true)
    }
}

/// The hardware page, as a list that opens: the processor, the graphics chip and the memory each with
/// their load, their last minutes and the applications behind it.
private struct AppLoadPage: View {
    let sensors: SensorsFeature
    let close: () -> Void

    @State private var cpuOpen: Bool
    @State private var gpuOpen: Bool
    @State private var memoryOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(sensors: SensorsFeature, opened: Set<String>, close: @escaping () -> Void) {
        self.sensors = sensors
        self.close = close
        _cpuOpen = State(initialValue: opened.contains("CPU"))
        _gpuOpen = State(initialValue: opened.contains("GPU"))
        _memoryOpen = State(initialValue: opened.contains("RAM"))
    }

    var body: some View {
        let now = sensors.snapshot
        let cores = Double(max(now.cores.count, 1))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: close) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                        Text("Capteurs").themeFont(.body, size: 11, weight: .semibold)
                    }
                    .foregroundStyle(.themeSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlayerPressStyle(diameter: 0))
                Spacer()
                Text("Matériel").themeFont(.display, size: 14, weight: .bold)
            }
            .frame(height: 22)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    usage(
                        "CPU", load: now.processor, open: $cpuOpen, history: sensors.history.map(\.processor),
                        apps: sensors.appLoads.map { ($0, "\(($0.cpu / cores).formatted(.number.precision(.fractionLength(1)))) %", $0.cpu) }
                            .sorted { $0.2 > $1.2 }.filter { $0.2 >= 0.05 })
                    usage(
                        "GPU", load: now.gpuLoad ?? 0, open: $gpuOpen, history: sensors.history.map { $0.gpuLoad ?? 0 },
                        apps: sensors.appLoads.map { ($0, "\($0.gpu.formatted(.number.precision(.fractionLength(1)))) %", $0.gpu) }
                            .sorted { $0.2 > $1.2 }.filter { $0.2 >= 0.05 })
                    if let memory = now.memory {
                        memoryRow(memory)
                        MemoryDetails(memory: memory)
                    }
                    scale
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
                .padding(.bottom, 14)
            }
            .scrollIndicators(.never)
            // Only the foot fades: a fade at the top would dim the first row.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: cpuOpen)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: gpuOpen)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: memoryOpen)
    }

    /// The four steps, with where each begins.
    private var scale: some View {
        HStack(spacing: 10) {
            ForEach(HeatZone.allCases, id: \.self) { zone in
                HStack(spacing: 4) {
                    Circle().fill(zone.loadColor).frame(width: 6, height: 6)
                    Text("\(zone.title) \(LoadScale.range(of: zone))").themeFont(.body, size: 9.5)
                        .foregroundStyle(.themeSecondary)
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    /// A heading row: chevron, name, bar, a pastille and the figure.
    private func heading(
        _ title: String, load: Double, color: Color, badge: (String, Color), open: Binding<Bool>
    ) -> some View {
        Button { open.wrappedValue.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(open.wrappedValue ? 90 : 0))
                    .foregroundStyle(.themeSecondary).frame(width: 10)
                Text(title).themeFont(.body, size: 12, weight: .semibold).frame(width: 38, alignment: .leading)
                Capsule().fill(.themeInk.opacity(0.1)).frame(height: 6)
                    .overlay(alignment: .leading) {
                        GeometryReader { space in
                            Capsule().fill(color).frame(width: max(space.size.width * min(max(load, 0), 1), load > 0.005 ? 4 : 0))
                        }
                    }
                HStack(spacing: 4) {
                    Circle().fill(badge.1).frame(width: 6, height: 6)
                    Text(badge.0).themeFont(.body, size: 10, weight: .semibold)
                }
                .padding(.horizontal, 7).frame(height: 18)
                .background(Capsule().fill(badge.1.opacity(0.16)))
                Text(load.formatted(.percent.precision(.fractionLength(0)))).themeFont(.body, size: 12, weight: .semibold)
                    .monospacedDigit().contentTransition(.numericText()).frame(width: 44, alignment: .trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(Int((load * 100).rounded())) pour cent, \(badge.0)")
        .accessibilityHint(open.wrappedValue ? "Replier" : "Déplier la liste des applications")
    }

    private func usage(
        _ title: String, load: Double, open: Binding<Bool>, history: [Double], apps: [(AppLoad, String, Double)]
    ) -> some View {
        let zone = LoadScale.zone(of: load)
        return VStack(alignment: .leading, spacing: 6) {
            heading(title, load: load, color: zone.loadColor, badge: (zone.title, zone.loadColor), open: open)
            if open.wrappedValue {
                LoadSpark(values: history, tint: zone.loadColor).frame(height: 26)
                appList(apps.map { ($0.0, $0.1) }, empty: "Aucune application active")
            }
        }
    }

    private func memoryRow(_ memory: MemoryReading) -> some View {
        let load = Double(memory.used) / Double(max(memory.total, 1))
        let badge: (String, Color) =
            switch memory.pressure {
            case 4: ("Critique", HeatZone.critical.loadColor)
            case 2: ("Avertissement", HeatZone.high.loadColor)
            default: ("Normale", HeatZone.normal.loadColor)
            }
        return VStack(alignment: .leading, spacing: 6) {
            heading("RAM", load: load, color: badge.1, badge: badge, open: $memoryOpen)
            if memoryOpen {
                LoadSpark(
                    values: sensors.history.map { $0.memory.map { Double($0.used) / Double(max($0.total, 1)) } ?? 0 },
                    tint: badge.1
                )
                .frame(height: 26)
                let rows = sensors.appLoads.filter { $0.memory > 0 }.sorted { $0.memory > $1.memory }
                appList(
                    rows.map { ($0, ByteCountFormatter.string(fromByteCount: Int64($0.memory), countStyle: .memory)) },
                    empty: "Mesure en cours…")
            }
        }
    }

    /// The applications behind a figure, the heaviest first, with their icons.
    @ViewBuilder private func appList(_ rows: [(AppLoad, String)], empty: String) -> some View {
        if !sensors.appsMeasured || rows.isEmpty {
            Text(sensors.appsMeasured ? empty : "Mesure en cours…").themeFont(.body, size: 10.5)
                .foregroundStyle(.themeSecondary).padding(.leading, 18)
        } else {
            VStack(spacing: 1) {
                ForEach(rows.prefix(40), id: \.0.id) { app, figure in
                    HStack(spacing: 8) {
                        AppIconView(path: app.path).frame(width: 18, height: 18)
                        Text(AppNames.readable(app.name)).themeFont(.body, size: 11.5).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(figure).themeFont(.body, size: 11.5, weight: .medium).monospacedDigit()
                            .foregroundStyle(.themeSecondary)
                    }
                    .frame(height: 22)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.leading, 18)
        }
    }
}

/// A load over the last minutes, from 0 to 100 %.
private struct LoadSpark: View {
    let values: [Double]
    let tint: Color

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let step = size.width / CGFloat(SensorsFeature.capacity - 1)
            let start = size.width - step * CGFloat(values.count - 1)
            var line = Path()
            for (index, value) in values.enumerated() {
                let point = CGPoint(x: start + step * CGFloat(index), y: 2 + (size.height - 4) * (1 - min(max(value, 0), 1)))
                index == 0 ? line.move(to: point) : line.addLine(to: point)
            }
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: start, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .color(tint.opacity(0.14)))
            context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
            var floor = Path()
            floor.move(to: CGPoint(x: 0, y: size.height - 0.5))
            floor.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
            context.stroke(floor, with: .color(.white.opacity(0.1)), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

/// What the memory is made of, and how long the Mac has been on.
private struct MemoryDetails: View {
    let memory: MemoryReading

    private func size(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            line("Utilisée", "\(size(memory.used)) sur \(size(memory.total))")
            line("Compressée", size(memory.compressed))
            line("Fichiers en cache", size(memory.cached))
            line("Swap utilisé", size(memory.swap))
            Text("Allumé depuis \(Duration.seconds(ProcessInfo.processInfo.systemUptime).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow)))")
                .themeFont(.body, size: 10.5).foregroundStyle(.themeSecondary).padding(.top, 2)
        }
        .padding(.leading, 18)
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).themeFont(.body, size: 11.5).foregroundStyle(.themeSecondary)
            Spacer()
            Text(value).themeFont(.body, size: 11.5, weight: .medium).monospacedDigit()
        }
    }
}

private struct AppIconView: View {
    let path: String?

    var body: some View {
        if let path {
            Image(nsImage: AppIcons.icon(for: path)).resizable().interpolation(.high)
        } else {
            Image(systemName: "gearshape").font(.system(size: 12)).foregroundStyle(.themeSecondary)
        }
    }
}

/// Icons of the apps listed, found once each.
@MainActor
private enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for path: String) -> NSImage {
        if let known = cache[path] { return known }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[path] = image
        return image
    }
}

/// System processes go by names written for programs; a few are said the way a person would.
private enum AppNames {
    private static let known = [
        "com.apple.WebKit.WebContent": "Contenu web (WebKit)",
        "com.apple.WebKit.GPU": "Graphismes web (WebKit)",
        "com.apple.WebKit.Networking": "Réseau web (WebKit)",
        "com.apple.appkit.xpc.openAndSavePanelService": "Fenêtres Ouvrir / Enregistrer",
        "WindowManager": "Gestionnaire de fenêtres",
        "clouddj": "iCloud",
        "cloudd": "iCloud",
        "bird": "iCloud Drive",
        "fileproviderd": "Fichiers (iCloud, Dropbox…)",
        "WindowServer": "Affichage (WindowServer)",
        "mediaanalysisd": "Analyse des photos",
        "replayd": "Enregistrement de l'écran",
    ]

    static func readable(_ name: String) -> String {
        if let nice = known[name] { return nice }
        return name.hasPrefix("com.apple.") ? String(name.dropFirst("com.apple.".count)) : name
    }
}
