// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import NotchTheme
import SwiftUI

/// A download in the closed pill: the blue ring filling up and the share received at one end, the
/// arrow in the ring turning to a check once done; the file's name at the other. Small on a notch: the ring alone, an arrow inside it.
struct DownloadPill: View {
    let activity: Activity

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func width(of activity: Activity) -> CGFloat {
        func measure(_ text: String?, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
            guard let text else { return 0 }
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            return ((text as NSString).size(withAttributes: [.font: font]).width * 1.04).rounded(.up)
        }
        let words =
            min(measure(activity.caption, 11.5, .semibold), 200) + measure(activity.title, 12.5, .semibold)
        // The padding, the ring, the gaps, and some air between the two ends.
        return min(max(words + 64, 150), 320)
    }

    private var done: Bool { activity.symbol == "checkmark" }

    var arrow: some View {
        Image(systemName: done ? "checkmark.circle.fill" : "arrow.down.circle.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white, DownloadRing.blue)
    }

    var ring: some View { DownloadRing(level: activity.level ?? 0, done: done, side: 16, line: 2.4) }

    /// The island's whole download: the blue ring, the arrow small inside it.
    var mark: some View {
        DownloadRing(level: activity.level ?? 0, done: done)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(["Téléchargement", activity.title].joined(separator: ", "))
    }

    var body: some View {
        HStack(spacing: 7) {
            ring
            Text(activity.title)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(DownloadRing.blue)
                .contentTransition(.numericText())
            Spacer(minLength: 6)
            if let caption = activity.caption {
                Text(caption).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                    .truncationMode(.middle)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .padding(.leading, 5)
        .padding(.trailing, 12)
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0), value: activity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            ["Téléchargement", activity.caption, activity.title].compactMap { $0 }.joined(separator: ", "))
    }
}
