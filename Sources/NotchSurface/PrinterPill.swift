// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import NotchTheme
import SwiftUI

/// A print in the closed pill, as the iPhone's Dynamic Island shows it: the maker's mark and how
/// the job stands at one end; the time left, the progress and its ring at the other, in Bambu's
/// green. The activity's symbol sets the color.
struct PrinterPill: View {
    let activity: Activity

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let green = Color(red: 0.19, green: 0.76, blue: 0.33)

    /// As wide as its words need.
    static func width(of activity: Activity) -> CGFloat {
        func measure(_ text: String?, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
            guard let text else { return 0 }
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            return ((text as NSString).size(withAttributes: [.font: font]).width * 1.04).rounded(.up)
        }
        let words =
            measure(activity.caption, 11.5, .semibold) + measure(activity.detail, 11.5, .medium)
            + measure(activity.title, 12.5, .semibold)
        // The padding, the mark, the ring, the gaps, and some air between the two ends.
        return min(max(words + 84, 170), 400)
    }

    var tint: Color {
        switch activity.symbol {
        case "pause.fill": .orange
        case "exclamationmark": .red
        default: Self.green
        }
    }

    /// The progress as a ring, a mark in it when the job has stopped.
    var ring: some View {
        let level = min(max(activity.level ?? 0, 0), 1)
        return ZStack {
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

    /// The island's whole print: the ring in Bambu's green, the maker's mark small inside it.
    var markedRing: some View {
        let level = min(max(activity.level ?? 0, 0), 1)
        return ZStack {
            Circle().stroke(tint.opacity(0.28), lineWidth: 2.6)
            Circle().trim(from: 0, to: level)
                .stroke(tint, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            BambuMark().fill(.white).frame(width: 6.5, height: 8.5)
        }
        .frame(width: 19, height: 19)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: level)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Imprimante", activity.title].joined(separator: ", "))
    }

    var body: some View {
        HStack(spacing: 7) {
            BambuMark().fill(.white).frame(width: 11, height: 14)
            if let caption = activity.caption {
                Text(caption)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 4)
            if let detail = activity.detail {
                Text(detail)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .contentTransition(.numericText(countsDown: true))
            }
            Text(activity.title)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .contentTransition(.numericText())
            ring
        }
        .monospacedDigit()
        .lineLimit(1)
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0), value: activity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Imprimante", activity.caption, activity.title, activity.detail].compactMap { $0 }.joined(separator: ", "))
    }
}
