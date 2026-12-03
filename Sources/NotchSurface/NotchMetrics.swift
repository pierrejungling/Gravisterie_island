// SPDX-License-Identifier: MIT
import AppKit
import NotchCore

/// Sizes and placement of one display's notch surface. Measurements come from PUBLIC AppKit APIs
/// (safeAreaInsets, auxiliaryTop*Area): no private frameworks. The math is pure, so tests run it
/// against representative displays instead of whatever screens the build machine has.
struct NotchMetrics: Equatable {
    /// The display's frame in global coordinates.
    var screen: CGRect
    /// The physical notch, a stand-in drawn on a display without one, or nil for the floating pill.
    var notch: CGSize?
    /// The camera is a floating island, as on a MacBook whose display has no notch: a black pill a few
    /// points under the top edge. `notch` is then that pill, and the surface floats where it does.
    var floating = false
    /// Where the notch is centered: the middle of the gap, which can sit a hair off the display's
    /// center (half a point left on a 14" MacBook Pro), or the display's center without a notch.
    var centerX: CGFloat

    static let flare: CGFloat = 6  // the outline's flared top corners, which meet the screen edge
    static let pill = CGSize(width: 80, height: 24)  // resting shape on a notchless display
    static let pillLevelWidth: CGFloat = 180  // the pill grown around a level, such as the volume
    static let pillMusicWidth: CGFloat = 100  // cover and bars, as Apple's Dynamic Island shows music

    /// Whether `activity` is what's playing, which a floating pill shows as Apple does.
    static func isMusic(_ activity: Activity) -> Bool {
        activity.feature == .media && ["music.note", "pause.fill"].contains(activity.symbol)
    }
    /// A print, which a floating pill shows as the iPhone's Dynamic Island does.
    static func isPrint(_ activity: Activity) -> Bool { activity.feature == .printer && activity.level != nil }
    /// A download into the Downloads folder, a blue ring of its own.
    static func isDownload(_ activity: Activity) -> Bool { activity.feature == .downloads && activity.level != nil }
    /// A coding agent's status, which a floating pill keeps small.
    static func isAgent(_ activity: Activity) -> Bool { activity.feature == .agents }

    /// The width of an activity a floating pill draws in a shape of its own.
    static func ownWidth(of activity: Activity) -> CGFloat? {
        isPrint(activity)
            ? PrinterPill.width(of: activity)
            : isDownload(activity) ? DownloadPill.width(of: activity) : isAgent(activity) ? ClaudePill.width(of: activity) : isMusic(activity) ? pillMusicWidth : nil
    }
    static let pillMaxWidth: CGFloat = 400  // the most the pill grows around a live activity
    static let pillInset: CGFloat = 3  // gap above the floating pill
    /// How far round a resting floating island the pointer wakes it, beside it and below it.
    static let islandReach = CGSize(width: 16, height: 10)
    /// The island as measured on a display that has one: as wide as the camera's gap, 9 pt shorter
    /// than the safe area, and 8.5 pt down from the top edge, so it ends at the safe area's.
    static let islandTop: CGFloat = 8.5
    static let islandShortfall: CGFloat = 9
    /// A gap this narrow is a camera island, not a notch cutout (a 14" MacBook Pro's is 185 pt).
    static let islandGapLimit: CGFloat = 120
    /// Between the island and the activities beside it.
    static let islandRing: CGFloat = 6
    static let hoverGrowth = CGSize(width: 12, height: 4)  // hover feedback
    static let activityWing: CGFloat = 120  // the most a live activity's row reaches past each side of the notch
    static let ongoingTab: CGFloat = 120  // the most an ongoing activity reaches beside the notch, over the menu bar
    static let wingInset: CGFloat = 10  // between an ongoing activity's symbol and the notch
    static let wingOutset: CGFloat = 12  // between its text and the tab's outer end
    static let meterDepth: CGFloat = 26  // room under the notch for a live activity's row
    static let rowPadding: CGFloat = 16  // at either end of that row
    static let labelSpacing: CGFloat = 6  // between a live activity's symbol and its text
    static let artworkSide: CGFloat = 18  // a cover shown in place of the symbol, such as what's playing
    static let overshootRoom: CGFloat = 1.08  // springy and jelly animations briefly overshoot

    /// The notch is the gap between the two auxiliary top areas; no insets means no notch, and then
    /// `standIn`, when given, is drawn in the middle of the top edge instead of the pill.
    init(screen: CGRect, safeAreaTop: CGFloat, left: CGRect?, right: CGRect?, standIn: CGSize? = nil) {
        self.screen = screen
        centerX = screen.midX
        notch = standIn
        if safeAreaTop > 0, let left, let right {
            let gap = max(0, right.minX - left.maxX)
            centerX = (left.maxX + right.minX) / 2
            if gap < Self.islandGapLimit {
                notch = CGSize(width: gap, height: safeAreaTop - Self.islandShortfall)
                floating = true
            } else {
                notch = CGSize(width: gap, height: safeAreaTop)
            }
        }
    }

    init(screen: NSScreen, standIn: CGSize? = nil) {
        self.init(
            screen: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            left: screen.auxiliaryTopLeftArea,
            right: screen.auxiliaryTopRightArea,
            standIn: standIn
        )
    }

    /// A 14" MacBook Pro's notch is 185 pt wide: the stand-in's width when there's no real one to copy.
    static let standInWidth: CGFloat = 185
    /// macOS's menu bar on a display without a notch, when the display can't say (it hides it).
    static let menuBarHeight: CGFloat = 24

    /// The stand-in notch for a display without one: as wide as the Mac's own notch, or a
    /// MacBook's, and exactly as tall as the display's menu bar, so it sits inside the bar.
    static func standIn(on screen: NSScreen, among screens: [NSScreen]) -> CGSize {
        // Without a stand-in, a display's metrics hold only its real notch.
        let real = screens.lazy.compactMap { NotchMetrics(screen: $0).notch }.first
        let bar = screen.frame.maxY - screen.visibleFrame.maxY
        return CGSize(width: real?.width ?? standInWidth, height: bar > 0 ? bar : menuBarHeight)
    }

    /// The camera housing, or on a notchless display the pill that stands in for it.
    var housing: CGSize { notch ?? Self.pill }

    /// Resting shape: inside the camera housing, so a closed notch can't be seen. The gap between the
    /// auxiliary areas already includes the cutout's flared top corners (about 4 pt; its bottom
    /// corners are about 8 pt), so the outline's wider flare keeps its body inside the housing's
    /// sides, and it stops a point short of the housing's bottom edge. On notchless displays, a pill.
    var compactSize: CGSize {
        guard let notch else { return Self.pill }
        return CGSize(width: notch.width, height: floating ? notch.height : notch.height - 1)
    }

    /// The open notch at the user's chosen size: never narrower than the notch plus room for the
    /// tabs, never larger than the display allows.
    func expandedSize(_ chosen: CGSize) -> CGSize {
        CGSize(
            width: min(max(chosen.width, housing.width + 80), screen.width - 32),
            height: min(chosen.height, screen.height * 0.6))
    }

    func size(
        for presentation: NotchPresentationState, expanded: CGSize = NotchPreferences.defaultExpandedSize
    ) -> CGSize {
        switch presentation {
        case .hidden, .suspended, .compact:
            compactSize
        case .hoverArmed:
            CGSize(width: housing.width + Self.hoverGrowth.width, height: housing.height + Self.hoverGrowth.height)
        case .transient(let activity) where notch != nil:
            // Left and right of the camera, in the height of the menu bar.
            CGSize(width: housing.width + wingGap + wings(for: [activity]).span, height: housing.height)
        case .transient(let activity) where notch == nil && (Self.isPrint(activity) || Self.isDownload(activity) || Self.isAgent(activity)):
            CGSize(width: Self.ownWidth(of: activity) ?? 0, height: housing.height)
        case .transient(let activity) where activity.level != nil:
            // A level (volume, battery) keeps to the notch's width: one row under the camera housing,
            // or inside the pill.
            notch == nil
                ? CGSize(width: Self.pillLevelWidth, height: housing.height)
                : CGSize(width: housing.width + Self.hoverGrowth.width, height: housing.height + Self.meterDepth)
        case .transient(let activity):
            // Its symbol and title side by side, in a row under the camera housing or inside the pill:
            // as wide as the notch, wider for a long title, up to a ceiling.
            CGSize(
                width: notch == nil
                    ? Self.isMusic(activity)
                        ? Self.pillMusicWidth
                        : min(max(housing.width, Self.rowWidth(for: activity)), Self.pillMaxWidth)
                    : min(
                        max(housing.width + Self.hoverGrowth.width, Self.rowWidth(for: activity)),
                        housing.width + Self.activityWing * 2),
                height: notch == nil ? housing.height : housing.height + Self.meterDepth)
        case .expanded, .pinned, .focused:
            expandedSize(expanded)
        }
    }

    /// The notch as `state` draws it: like `size(for:)`, but a resting notch with an ongoing activity
    /// grows a tab for it beside the camera, or shows it inside the pill, and hovered it grows a
    /// little more.
    func size(for state: NotchState, expanded: CGSize = NotchPreferences.defaultExpandedSize) -> CGSize {
        guard let resting = state.restingActivity else { return size(for: state.presentation, expanded: expanded) }
        let growth = state.presentation == .hoverArmed ? Self.hoverGrowth : .zero
        if notch != nil {
            let wings = wings(for: wingActivities(in: state))
            return CGSize(
                width: housing.width + wingGap + wings.span + growth.width, height: housing.height + growth.height)
        }
        // A floating pill shows several ongoing activities side by side.
        if notch == nil {
            let row = row(for: state)
            if row.shown.count > 1 {
                return CGSize(width: row.width + growth.width, height: housing.height + growth.height)
            }
        }
        let width =
            notch == nil
            ? Self.ownWidth(of: resting) ?? min(max(housing.width, Self.rowWidth(for: resting)), Self.pillMaxWidth)
            : housing.width
        return CGSize(width: width + growth.width, height: housing.height + growth.height)
    }

    /// The wings an activity or several take on a camera notch: what the display leaves of its menu
    /// bar beside the notch is the room.
    func wings(for activities: [Activity]) -> WingLayout {
        guard let notch else { return WingLayout() }
        return WingLayout.make(activities, room: (screen.width - notch.width) / 2, compact: floating)
    }

    /// Whether the activities live in the menu bar instead of beside the island (a test, switched
    /// with the `menuBarActivities` default).
    var inMenuBar: Bool { floating && UserDefaults.standard.bool(forKey: "menuBarActivities") }

    /// The activities a notch's wings show in `state`, while it rests or announces one.
    func wingActivities(in state: NotchState) -> [Activity] {
        if inMenuBar { return [] }
        return switch state.presentation {
        case .transient(let activity): [activity]
        default: state.restingActivities
        }
    }

    /// What the resting pill shows of the ongoing activities, and how wide.
    func row(for state: NotchState) -> (shown: [Activity], hidden: Int, width: CGFloat) {
        LiveRowLayout.fit(state.restingActivities, in: rowLimit)
    }

    private var rowLimit: CGFloat { min(LiveRowLayout.widest, screen.width * 0.7) }

    /// How far the shape sits right of center: half the difference between its wings, so the camera
    /// stays where it is and the wider side reaches out, the right one, which leaves the menus be.
    func offset(for state: NotchState) -> CGFloat {
        guard notch != nil else { return 0 }
        switch state.presentation {
        case .compact, .hoverArmed, .transient:
            let wings = wings(for: wingActivities(in: state))
            return (wings.right - wings.left) / 2
        default: return 0
        }
    }

    /// A live activity's symbol and title side by side, measured in the fonts they're drawn in. A
    /// countdown makes room for its longest reading.
    static func labelWidth(for activity: Activity, now: Date = .now) -> CGFloat {
        var text = activity.title
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        if let countdown = activity.countdown {
            text = countdown.timeIntervalSince(now) >= 3600 ? "0:00:00" : "00:00"
        }
        let symbol =
            activity.artwork != nil
            ? artworkSide
            : NSImage(systemSymbolName: activity.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))?.size.width
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        // Measured in the system font; themes may draw wider faces and icons, so leave them room.
        return ((symbol ?? 16) + labelSpacing + width * 1.1).rounded(.up) + 4
    }

    /// A one-shot activity's row: its label with room at either end.
    static func rowWidth(for activity: Activity) -> CGFloat {
        labelWidth(for: activity) + rowPadding * 2
    }

    /// How far an ongoing activity's tab reaches beside the notch: just enough for its label, up to
    /// a ceiling, since it stays over the menu bar.
    static func tab(for activity: Activity, now: Date = .now) -> CGFloat {
        min(labelWidth(for: activity, now: now) + wingInset + wingOutset, ongoingTab)
    }

    /// Gap between the top of the display and the shape: none on a notch, a little above a pill.
    var topInset: CGFloat { floating ? Self.islandTop : notch == nil ? Self.pillInset : 0 }

    /// Room between the island's ring and what sits beside it, on both sides together.
    var wingGap: CGFloat { floating ? 2 * Self.islandRing : 0 }

    /// Where the pointer counts as over a notch of `size` in `panel`, in screen coordinates. It
    /// reaches past the top of the display: a pointer pushed against the top edge sits at exactly the
    /// display's maxY, which a rect ending there doesn't contain. The gap above a pill counts too.
    func hoverFrame(for size: CGSize, in panel: CGRect) -> CGRect {
        CGRect(
            x: panel.midX - size.width / 2, y: panel.maxY - topInset - size.height,
            width: size.width, height: size.height + topInset + 1)
    }

    /// The fixed panel: big enough for every state at the largest size the notch can be resized to,
    /// with room for springy overshoot, pinned to the top and centered on the notch. The window never
    /// moves or resizes; only the shape inside it animates.
    var panelFrame: CGRect {
        let largest = [
            size(for: .hoverArmed),
            CGSize(width: housing.width + Self.activityWing * 2, height: housing.height + Self.meterDepth),
            CGSize(width: Self.pillMaxWidth, height: housing.height),
            CGSize(
                width: notch == nil ? rowLimit + Self.hoverGrowth.width : 0,
                height: housing.height),
            // The wings reach out on both sides, the right one furthest.
            CGSize(width: housing.width + wingGap + 2 * (WingLayout.leftLimit + 300), height: housing.height),
            size(for: .expanded(tab: .media), expanded: NotchPreferences.maximumExpandedSize),
        ]
        let width = min(largest.map(\.width).max()! * Self.overshootRoom, screen.width)
        let height = min(largest.map(\.height).max()! * Self.overshootRoom + topInset, screen.height)
        return CGRect(x: centerX - width / 2, y: screen.maxY - height, width: width, height: height)
    }
}
