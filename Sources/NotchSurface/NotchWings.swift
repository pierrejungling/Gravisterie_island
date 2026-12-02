// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import NotchTheme
import SwiftUI

/// Live activities on a camera notch, as the Dynamic Island has them: what each one is at the left
/// of the camera, what it says at the right. The left stays small, so it doesn't cover the app's
/// menus; the right carries the words. Several activities share the wings, their marks on the left
/// and their readings on the right, in the same order.
struct WingLayout: Equatable {
    struct Item: Equatable {
        var activity: Activity
        var glyph: CGFloat
        var reading: CGFloat
    }

    var items: [Item] = []
    var hidden = 0
    /// A floating island's wings: one mark each, as the iPhone's Dynamic Island keeps them, and as
    /// at the left of the camera, where the menu bar leaves room.
    var compact = false
    /// How far the shape reaches past each side of the camera housing.
    var left: CGFloat = 0
    var right: CGFloat = 0

    static let spacing: CGFloat = 7
    /// Between a wing's outer end and its content, and between the content and the camera.
    static let outer: CGFloat = 13
    static let inner: CGFloat = 6
    static let leftLimit: CGFloat = 130
    static let moreWidth: CGFloat = 22

    /// Whether `activities` fit in the room the display leaves, most important first; the rest are
    /// counted. The shape is the camera plus the wings, never narrower than it.
    static func make(_ activities: [Activity], room: CGFloat, compact: Bool = false) -> WingLayout {
        guard !activities.isEmpty else { return WingLayout() }
        let ordered = LiveRowLayout.ordered(activities)
        var shown = ordered
        var layout = measured(shown, compact)
        let limit = min(300, max(room - 20, 100))
        while layout.right > limit || layout.left > leftLimit, shown.count > 1 {
            // Drop the one that matters least: the last in order.
            shown.removeLast()
            layout = measured(shown, compact)
            layout.hidden = ordered.count - shown.count
            layout.right += moreWidth + spacing
            if compact { layout.left += moreWidth + spacing; layout.right = 0 }
        }
        return layout
    }

    private static func measured(_ activities: [Activity], _ compact: Bool) -> WingLayout {
        let single = activities.count == 1
        let items = activities.map {
            Item(
                activity: $0, glyph: glyph(of: $0, compact: compact),
                reading: compact ? 0 : reading(of: $0, full: single))
        }
        var layout = WingLayout(items: items)
        layout.compact = compact
        if compact {
            // One mark per activity, all at the left of the camera: the right is left to the island.
            let widths = items.map(\.glyph)
            layout.left = widths.reduce(0, +) + spacing * CGFloat(max(widths.count - 1, 0)) + outer + inner
            layout.right = 0
            return layout
        }
        func total(_ widths: [CGFloat]) -> CGFloat {
            let used = widths.filter { $0 > 0 }
            return used.reduce(0, +) + spacing * CGFloat(max(used.count - 1, 0))
        }
        layout.left = total(items.map(\.glyph)) + outer + inner
        layout.right = total(items.map(\.reading)) + outer + inner
        if compact { layout.left = max(layout.left, layout.right); layout.right = layout.left }
        return layout
    }

    static func glyph(of activity: Activity, compact: Bool = false) -> CGFloat {
        if NotchMetrics.isMusic(activity) { return compact ? 22 : 20 }
        if compact, NotchMetrics.isPrint(activity) || NotchMetrics.isDownload(activity) { return 19 }
        if NotchMetrics.isDownload(activity) { return 14 }
        if NotchMetrics.isPrint(activity) { return 12 }
        if NotchMetrics.isAgent(activity) { return 13 }
        return activity.artwork != nil ? 18 : 14
    }

    private static func text(_ string: String?, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
        guard let string else { return 0 }
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        return ((string as NSString).size(withAttributes: [.font: font]).width * 1.05).rounded(.up)
    }

    /// What the right side needs. Alone, an activity says all it has; among others, only its figure.
    static func reading(of activity: Activity, full: Bool) -> CGFloat {
        if NotchMetrics.isMusic(activity) { return 23 }
        if NotchMetrics.isPrint(activity) {
            let figure = text(activity.title, 12.5, .semibold) + 5 + 14
            guard full else { return figure }
            let words = text(activity.caption, 11.5, .semibold)
            let detail = text(activity.detail, 11.5, .medium)
            return words + (detail > 0 ? 8 + detail : 0) + 8 + figure
        }
        if NotchMetrics.isDownload(activity) {
            let figure = text(activity.title, 12.5, .semibold) + 5 + 14
            guard full else { return figure }
            return min(text(activity.caption, 11.5, .semibold), 150) + 8 + figure
        }
        if NotchMetrics.isAgent(activity) {
            switch ClaudePill.mood(of: activity) {
            case .working: return 46
            case .waiting, .done:
                return full ? text(activity.caption, 11.5, .semibold) + 6 + 13 : 13
            }
        }
        if let level = activity.level, activity.countdown == nil {
            _ = level
            return 46 + 6 + max(text(activity.title, 11, .semibold), 30)
        }
        if activity.countdown != nil { return text("00:00:00", 12, .medium) }
        return min(text(activity.title, 12, .medium), full ? 170 : 80)
    }
}

/// The wings' content: marks at the left of the camera, readings at the right.
struct NotchWings: View {
    let layout: WingLayout
    let housing: CGFloat
    /// Several activities: each can be pointed at and clicked for its own tab.
    let point: (FeatureID?) -> Void
    let choose: (FeatureID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if layout.compact { compactBody } else { wideBody }
    }

    /// An island's wings: each activity one small mark, all at the left of the camera, hugging it.
    private var compactBody: some View {
        let several = layout.items.count > 1
        return HStack(spacing: 0) {
            HStack(spacing: WingLayout.spacing) {
                ForEach(layout.items.indices, id: \.self) { index in
                    interactive(layout.items[index].activity, several) { mark(layout.items[index].activity) }
                }
                if layout.hidden > 0 {
                    Text("+\(layout.hidden)").font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(.trailing, WingLayout.inner)
            .frame(width: layout.left, alignment: .trailing)
            Color.clear.frame(width: housing)
        }
        .foregroundStyle(.white)
        .animation(reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.15), value: layout.items.map(\.activity.feature))
        .accessibilityElement(children: .combine)
    }

    private func mark(_ activity: Activity) -> some View { ActivityMark(activity: activity) }

    @ViewBuilder private var wideBody: some View {
        let several = layout.items.count > 1
        HStack(spacing: 0) {
            HStack(spacing: WingLayout.spacing) {
                ForEach(layout.items.indices.filter { layout.items[$0].glyph > 0 }, id: \.self) { index in
                    interactive(layout.items[index].activity, several) {
                        glyph(layout.items[index].activity)
                    }
                }
            }
            .padding(layout.compact ? .trailing : .leading, layout.compact ? WingLayout.inner : WingLayout.outer)
            .frame(width: layout.left, alignment: layout.compact ? .trailing : .leading)
            Color.clear.frame(width: housing)
            HStack(spacing: WingLayout.spacing) {
                ForEach(layout.items.indices.filter { layout.items[$0].reading > 0 }, id: \.self) { index in
                    interactive(layout.items[index].activity, several) {
                        reading(layout.items[index].activity, full: !several && !layout.compact)
                    }
                }
                if layout.hidden > 0 {
                    Text("+\(layout.hidden)").font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(layout.compact ? .leading : .trailing, layout.compact ? WingLayout.inner : WingLayout.outer)
            .frame(width: layout.right, alignment: layout.compact ? .leading : .trailing)
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .monospacedDigit()
        .animation(reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.15), value: layout.items.map(\.activity.feature))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func interactive(_ activity: Activity, _ several: Bool, @ViewBuilder _ content: () -> some View)
        -> some View
    {
        if several {
            content()
                .contentShape(Rectangle())
                .onHover { point($0 ? activity.feature : nil) }
                .onTapGesture { if let feature = activity.feature { choose(feature) } }
        } else {
            content()
        }
    }

    // MARK: Left of the camera

    @ViewBuilder private func glyph(_ activity: Activity) -> some View {
        if NotchMetrics.isMusic(activity) {
            if layout.compact { MusicPill(activity: activity).bars } else { MusicPill(activity: activity).cover }
        } else if NotchMetrics.isPrint(activity) {
            BambuMark().fill(.white).frame(width: 11, height: 14)
        } else if NotchMetrics.isDownload(activity) {
            DownloadPill(activity: activity).arrow
        } else if NotchMetrics.isAgent(activity) {
            if ClaudePill.mood(of: activity) == .working {
                ClaudeSpinner().frame(width: 14, height: 14)
            } else {
                ClaudeMark().fill(ClaudePill.clay).frame(width: 13, height: 13)
            }
        } else if let artwork = activity.artwork.flatMap(NSImage.init(data:)) {
            Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                .frame(width: 18, height: 18).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else {
            ThemeSymbol(activity.symbol).themeFont(.body, size: 12, weight: .semibold)
        }
    }

    // MARK: Right of the camera

    @ViewBuilder private func reading(_ activity: Activity, full: Bool) -> some View {
        if NotchMetrics.isMusic(activity) {
            MusicPill(activity: activity).bars
        } else if NotchMetrics.isPrint(activity) {
            let pill = PrinterPill(activity: activity)
            if layout.compact { pill.ring } else {
            HStack(spacing: 5) {
                if full {
                    if let caption = activity.caption {
                        Text(caption).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(pill.tint)
                    }
                    if let detail = activity.detail {
                        Text(detail).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                            .padding(.leading, 3)
                    }
                }
                Text(activity.title).font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(pill.tint).padding(.leading, full ? 3 : 0)
                pill.ring
            }
            }
        } else if NotchMetrics.isDownload(activity) {
            let pill = DownloadPill(activity: activity)
            HStack(spacing: 5) {
                if full {
                    if let caption = activity.caption {
                        Text(caption).font(.system(size: 11.5, weight: .semibold)).frame(maxWidth: 150)
                            .truncationMode(.middle)
                    }
                }
                Text(activity.title).font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(DownloadRing.blue).padding(.leading, full ? 3 : 0)
                pill.ring
            }
        } else if NotchMetrics.isAgent(activity) {
            let pill = ClaudePill(activity: activity)
            switch ClaudePill.mood(of: activity) {
            case .working: pill.elapsed
            case .waiting:
                HStack(spacing: 6) {
                    if full, let word = activity.caption {
                        Text(word).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(ClaudePill.amber)
                    }
                    pill.beacon
                }
            case .done:
                HStack(spacing: 5) {
                    if full, let word = activity.caption { Text(word).font(.system(size: 11.5, weight: .semibold)) }
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white, PrinterPill.green)
                }
            }
        } else if let level = activity.level, activity.countdown == nil {
            HStack(spacing: 6) {
                Capsule().fill(.white.opacity(0.25)).frame(width: 46, height: 5)
                    .overlay(alignment: .leading) {
                        Capsule().fill(.white).frame(width: 46 * min(max(level, 0), 1))
                    }
                Text(activity.title).font(.system(size: 11, weight: .semibold)).frame(minWidth: 30, alignment: .trailing)
            }
        } else if let countdown = activity.countdown {
            let now = Date.now
            Text(timerInterval: now...max(countdown, now), countsDown: true).font(.system(size: 12, weight: .medium))
        } else {
            Text(activity.title).font(.system(size: 12, weight: .medium)).truncationMode(.tail)
        }
    }
}

extension WingLayout {
    /// The wings' two sides together, past the camera housing.
    var span: CGFloat { left + right }
}

/// One activity as a single small mark: the print's ring with the maker's mark in it, the music's
/// bars, the agent's spark. Used beside the camera and in the menu bar.
struct ActivityMark: View {
    let activity: Activity

    var body: some View {
        if NotchMetrics.isMusic(activity) {
            MusicPill(activity: activity).bars
        } else if NotchMetrics.isPrint(activity) {
            PrinterPill(activity: activity).markedRing
        } else if NotchMetrics.isDownload(activity) {
            DownloadPill(activity: activity).mark
        } else if NotchMetrics.isAgent(activity) {
            ClaudePill(activity: activity).liveMark
        } else if let artwork = activity.artwork.flatMap(NSImage.init(data:)) {
            Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                .frame(width: 18, height: 18).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else {
            ThemeSymbol(activity.symbol).themeFont(.body, size: 12, weight: .semibold)
        }
    }
}
