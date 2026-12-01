// SPDX-License-Identifier: MIT
import NotchCore
import NotchTheme
import SwiftUI

/// A print in the closed pill, as the iPhone's Dynamic Island shows it: the maker's mark and the
/// time left at one end, the progress in Bambu's green and its ring at the other. The activity's
/// symbol says how the job stands.
struct PrinterPill: View {
    let activity: Activity

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let green = Color(red: 0.19, green: 0.76, blue: 0.33)

    private var tint: Color {
        switch activity.symbol {
        case "pause.fill": .orange
        case "exclamationmark": .red
        default: Self.green
        }
    }

    var body: some View {
        let level = min(max(activity.level ?? 0, 0), 1)
        HStack(spacing: 7) {
            BambuMark().fill(.white).frame(width: 11, height: 14)
            if let detail = activity.detail {
                Text(detail)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .contentTransition(.numericText(countsDown: true))
            }
            Spacer(minLength: 4)
            Text(activity.title)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .contentTransition(.numericText())
            ZStack {
                Circle().stroke(tint.opacity(0.28), lineWidth: 2.8)
                Circle().trim(from: 0, to: level)
                    .stroke(tint, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if activity.symbol == "checkmark" || activity.symbol == "exclamationmark" || activity.symbol == "pause.fill" {
                    Image(systemName: activity.symbol).font(.system(size: 6.5, weight: .heavy)).foregroundStyle(tint)
                }
            }
            .frame(width: 14, height: 14)
        }
        .monospacedDigit()
        .lineLimit(1)
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0), value: activity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Imprimante", activity.title, activity.detail].compactMap { $0 }.joined(separator: ", "))
    }
}
