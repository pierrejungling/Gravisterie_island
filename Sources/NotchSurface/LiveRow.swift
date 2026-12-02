// SPDX-License-Identifier: MIT
import NotchCore
import NotchTheme
import SwiftUI

/// Several live activities side by side in the same black pill as one, a hairline between them, at
/// the same height, so it stays inside the menu bar. The pill grows and shrinks with their number.
/// Pointing at one opens its tab; clicking does too.
struct LiveRow<Label: View>: View {
    let activities: [Activity]
    /// How many didn't fit.
    let hidden: Int
    let point: (FeatureID?) -> Void
    let choose: (FeatureID) -> Void
    /// What a bubble holds for an activity with no shape of its own.
    @ViewBuilder let label: (Activity) -> Label

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: LiveRowLayout.spacing) {
            ForEach(activities, id: \.feature) { activity in
                if activity.feature != activities.first?.feature { separator }
                bubble(activity)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
            }
            if hidden > 0 {
                Text("+\(hidden)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: LiveRowLayout.moreWidth)
            }
        }
        .padding(.horizontal, LiveRowLayout.inset)
        .animation(reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.18), value: activities.map(\.feature))
    }

    private var separator: some View {
        Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 12).accessibilityHidden(true)
    }

    private func bubble(_ activity: Activity) -> some View {
        Group {
            if NotchMetrics.isPrint(activity) {
                PrinterPill(activity: activity)
            } else if NotchMetrics.isDownload(activity) {
                DownloadPill(activity: activity)
            } else if NotchMetrics.isAgent(activity) {
                ClaudePill(activity: activity)
            } else if NotchMetrics.isMusic(activity) {
                MusicPill(activity: activity)
            } else {
                label(activity).padding(.horizontal, 10)
            }
        }
        .frame(width: LiveRowLayout.width(of: activity), height: LiveRowLayout.bubbleHeight)
        .contentShape(Rectangle())
        .onHover { point($0 ? activity.feature : nil) }
        .onTapGesture { if let feature = activity.feature { choose(feature) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// The row's measures, which both the pill's size and its drawing follow.
enum LiveRowLayout {
    static let bubbleHeight: CGFloat = 24
    static let spacing: CGFloat = 1
    static let separatorWidth: CGFloat = 1
    static let inset: CGFloat = 2
    static let moreWidth: CGFloat = 26
    /// The row never takes more than this, nor more than most of a narrow screen.
    static let widest: CGFloat = 1100

    static func width(of activity: Activity) -> CGFloat {
        if NotchMetrics.isPrint(activity) { return PrinterPill.width(of: activity) }
        if NotchMetrics.isDownload(activity) { return DownloadPill.width(of: activity) }
        if NotchMetrics.isMusic(activity) { return 104 }
        if NotchMetrics.isAgent(activity) { return ClaudePill.width(of: activity) }
        return min(max(NotchMetrics.labelWidth(for: activity) + 22, 76), 240)
    }

    /// The same places every time, whatever came first: what's playing, the print, the timer, the
    /// calendar, the agent, then the rest by name.
    static func ordered(_ activities: [Activity]) -> [Activity] {
        let places: [FeatureID] = [.media, .printer, .downloads, .timer, .calendar, .agents]
        func rank(_ activity: Activity) -> (Int, String) {
            (activity.feature.flatMap(places.firstIndex(of:)) ?? places.count, activity.feature?.rawValue ?? "")
        }
        return activities.sorted { rank($0) < rank($1) }
    }

    /// What fits in `limit`, the most urgent first in, in their places; and how many are left over.
    static func fit(_ activities: [Activity], in limit: CGFloat) -> (shown: [Activity], hidden: Int, width: CGFloat) {
        var shown: [Activity] = []
        var used = inset * 2
        for activity in activities {
            let next = used + width(of: activity) + (shown.isEmpty ? 0 : spacing * 2 + separatorWidth)
            let reserve = shown.count + 1 < activities.count ? moreWidth + spacing : 0
            guard shown.isEmpty || next + reserve <= limit else { break }
            shown.append(activity)
            used = next
        }
        let hidden = activities.count - shown.count
        if hidden > 0 { used += moreWidth + spacing }
        return (ordered(shown), hidden, used)
    }
}
