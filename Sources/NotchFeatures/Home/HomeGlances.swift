// SPDX-License-Identifier: MIT
import NotchTheme
import SwiftUI

/// The Sensors tab at a glance: the chip's temperature in its color, the fans, and the last minutes.
struct SensorsGlance<Header: View>: View {
    let sensors: SensorsFeature
    let secondary: Color
    @ViewBuilder let header: () -> Header

    var body: some View {
        let now = sensors.snapshot
        ViewThatFits(in: .vertical) {
            column(now, header: true, spark: true, extras: true)
            column(now, header: true, spark: true, extras: false)
            column(now, header: true, spark: false, extras: false)
            column(now, header: false, spark: false, extras: false)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func column(_ now: SensorSnapshot, header showsHeader: Bool, spark: Bool, extras: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if showsHeader { header() }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(now.chip.map { "\(Int($0.rounded())) °" } ?? "—")
                    .themeFont(.display, size: 24, weight: .bold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(now.chip.map { AnyShapeStyle(SensorKind.chip.color(for: $0)) } ?? AnyShapeStyle(secondary))
                if let chip = now.chip {
                    Text(SensorKind.chip.zone(of: chip).title).themeFont(.body, size: 10, weight: .semibold)
                        .foregroundStyle(SensorKind.chip.color(for: chip))
                }
            }
            if let fan = now.fans.first {
                HStack(spacing: 4) {
                    ThemeSymbol("fan").themeFont(.body, size: 9.5, weight: .semibold)
                    Text("\(Int(fan.rpm.rounded())) tr/min").monospacedDigit()
                }
                .themeFont(.body, size: 10)
                .foregroundStyle(secondary)
            }
            if extras {
                Text(
                    [now.storage.map { "SSD \(Int($0.rounded())) °" }, now.battery.map { "Batt. \(Int($0.rounded())) °" }]
                        .compactMap { $0 }.joined(separator: " · ")
                )
                .themeFont(.body, size: 10).foregroundStyle(secondary)
            }
            if spark { Spark(values: sensors.history.compactMap(\.chip)).frame(height: 18) }
            Spacer(minLength: 0)
        }
    }
}

/// The chip's last minutes as a thin line, colored by how hot it is.
private struct Spark: View {
    let values: [Double]

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let low = max((values.min() ?? 30) - 3, 0), high = max((values.max() ?? 60) + 3, low + 12)
            let step = size.width / CGFloat(SensorsFeature.capacity - 1)
            let start = size.width - step * CGFloat(values.count - 1)
            for index in 1..<values.count {
                var segment = Path()
                func point(_ i: Int) -> CGPoint {
                    CGPoint(x: start + step * CGFloat(i), y: size.height * (1 - (values[i] - low) / (high - low)))
                }
                segment.move(to: point(index - 1))
                segment.addLine(to: point(index))
                context.stroke(
                    segment, with: .color(SensorKind.chip.color(for: values[index])),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The 3D printer at a glance: its job as a ring with the time left, or what it's doing.
struct PrinterGlance<Header: View>: View {
    let printer: PrinterFeature
    let secondary: Color
    @ViewBuilder let header: () -> Header

    var body: some View {
        let status = printer.status
        VStack(alignment: .leading, spacing: 4) {
            header()
            if printer.account == nil {
                Text("Connecte ton compte Bambu Lab pour la suivre.")
                    .themeFont(.body, size: 10.5).foregroundStyle(secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            } else if status.stage.isBusy || status.stage == .finished || status.stage == .failed {
                job(status)
            } else {
                HStack(spacing: 7) {
                    BambuMark().fill(PrinterView.green).frame(width: 11, height: 14)
                    Text(printer.line == .live ? status.stage.title : "Connexion…")
                        .themeFont(.body, size: 11.5, weight: .semibold)
                }
                if let bed = status.bed, bed.now > 0 {
                    Text("Plateau \(bed.now) °").themeFont(.body, size: 10).foregroundStyle(secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func job(_ status: PrinterStatus) -> some View {
        let tint: Color = status.stage == .failed ? .red : status.stage == .paused ? .orange : PrinterView.green
        let level = status.stage == .finished ? 1 : Double(min(max(status.percent, 0), 100)) / 100
        let ring = ZStack {
                Circle().stroke(tint.opacity(0.25), lineWidth: 4)
                Circle().trim(from: 0, to: level).stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if status.stage == .finished {
                    ThemeSymbol("checkmark").themeFont(.body, size: 12, weight: .bold).foregroundStyle(tint)
                } else {
                    Text("\(status.percent)").themeFont(.numbers, size: 12, weight: .bold).monospacedDigit()
                }
            }
            .frame(width: 38, height: 38)
        let words = VStack(alignment: .leading, spacing: 1) {
            Text(status.stage == .printing ? left(status) : status.stage.title)
                .themeFont(.body, size: 11.5, weight: .semibold)
            if !status.file.isEmpty {
                Text(status.file.replacingOccurrences(of: ".gcode.3mf", with: "").replacingOccurrences(of: ".3mf", with: ""))
                    .themeFont(.body, size: 10).foregroundStyle(secondary)
            }
        }
        // A narrow tile keeps the ring alone.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { ring; words }
            ring
        }
    }

    /// "fin 18:42", or the minutes left.
    private func left(_ status: PrinterStatus) -> String {
        if let end = status.end { return "fin \(end.formatted(date: .omitted, time: .shortened))" }
        if let minutes = status.minutesLeft {
            return minutes >= 60 ? "reste \(minutes / 60) h \(minutes % 60) min" : "reste \(minutes) min"
        }
        return "Impression"
    }
}
