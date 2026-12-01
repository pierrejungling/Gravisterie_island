// SPDX-License-Identifier: MIT
import AppKit
import CoreGraphics
import NotchCore
import SwiftUI
import Testing

@testable import NotchSurface

/// As measured on hardware: the gap sits half a point left of the display's center.
private let macBookPro14 = NotchMetrics(
    screen: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
    left: CGRect(x: 0, y: 950, width: 663, height: 32), right: CGRect(x: 848, y: 950, width: 664, height: 32))
private let macBookPro16 = NotchMetrics(
    screen: CGRect(x: 0, y: 0, width: 1728, height: 1117), safeAreaTop: 38,
    left: CGRect(x: 0, y: 1079, width: 764, height: 38), right: CGRect(x: 964, y: 1079, width: 764, height: 38))
/// A notchless external display to the left of the built-in one.
private let external = NotchMetrics(
    screen: CGRect(x: -2560, y: 180, width: 2560, height: 1440), safeAreaTop: 0, left: nil, right: nil)
/// The same display with a notch drawn in its 24 pt menu bar, as wide as the MacBook's.
private let externalWithNotch = NotchMetrics(
    screen: CGRect(x: -2560, y: 180, width: 2560, height: 1440), safeAreaTop: 0, left: nil, right: nil,
    standIn: CGSize(width: 185, height: 24))

private let song = Activity(feature: .media, symbol: "music.note", title: "Song", duration: .seconds(2))
private let volume = Activity(
    feature: nil, symbol: "speaker.wave.2.fill", title: "50%", level: 0.5, duration: .seconds(1))

struct NotchMetricsTests {
    static let displays = [macBookPro14, macBookPro16, external, externalWithNotch]
    static let presentations: [NotchPresentationState] = [
        .compact, .hoverArmed, .transient(song), .transient(volume), .expanded(tab: .media), .pinned(tab: .notes),
        .focused(tab: .notes, pinned: false),
    ]

    @Test(arguments: displays)
    func thePanelIsPinnedToTheTopAndCenteredOnTheNotch(metrics: NotchMetrics) {
        let panel = metrics.panelFrame
        #expect(abs(panel.midX - metrics.centerX) < 0.001)
        #expect(abs(panel.maxY - metrics.screen.maxY) < 0.5)
        #expect(metrics.screen.contains(panel))
    }

    @Test(arguments: displays)
    func aLevelActivityOnANotchSitsBesideTheCamera(metrics: NotchMetrics) {
        let level = metrics.size(for: .transient(volume))
        let housing = metrics.housing
        if metrics.notch != nil {
            #expect(level.height == housing.height, "in the menu bar, not under the camera")
            #expect(level.width > housing.width, "its mark at the left of the camera, its reading at the right")
        } else {
            #expect(
                level == CGSize(width: NotchMetrics.pillLevelWidth, height: housing.height),
                "the small pill widens for its meter")
        }
    }

    /// Its symbol and title side by side, like a level's row: under the camera, or inside the pill.
    @Test(arguments: displays)
    func aLiveActivityKeepsItsSymbolAndTitleTogether(metrics: NotchMetrics) {
        let title = String(repeating: "A very long video title ", count: 4)
        let longActivity = Activity(feature: .media, symbol: "play.fill", title: title, duration: .zero)
        let short = metrics.size(for: .transient(song))
        let long = metrics.size(for: .transient(longActivity))
        if metrics.notch == nil {
            #expect(short.width >= metrics.housing.width, "the small pill grows to fit its label")
        }
        #expect(short.width < long.width, "a long one widens the row")
        let ceiling =
            metrics.notch == nil
            ? NotchMetrics.pillMaxWidth : metrics.housing.width + metrics.wings(for: [longActivity]).span
        #expect(long.width == ceiling, "up to a ceiling")
        #expect(long.height == short.height && long.width <= metrics.panelFrame.width)
    }

    @Test(arguments: displays)
    func anOngoingActivityRestsBesideTheCamera(metrics: NotchMetrics) {
        let project = Activity(
            feature: .agents, symbol: "hand.raised.fill", title: String(repeating: "project ", count: 10),
            duration: .zero, caption: "Action requise")
        var state = NotchState()
        _ = state.handle(.show)
        _ = state.handle(.setOngoing(project))
        let resting = metrics.size(for: state)
        let housing = metrics.housing
        #expect(resting.height == housing.height, "in the menu bar, never over windows")
        if metrics.notch != nil {
            let wings = metrics.wings(for: [project])
            #expect(resting.width == housing.width + wings.span && wings.left > 0 && wings.right > wings.left)
            // The camera stays where it is: the shape moves right by half the difference of its wings.
            let offset = metrics.offset(for: state)
            #expect(offset == (wings.right - wings.left) / 2)
            let frame = metrics.hoverFrame(for: resting, in: metrics.panelFrame).offsetBy(dx: offset, dy: 0)
            #expect(abs(frame.minX - (metrics.centerX - housing.width / 2 - wings.left)) < 0.001)
            #expect(frame.minX >= metrics.panelFrame.minX && frame.maxX <= metrics.panelFrame.maxX)
        } else {
            #expect(metrics.offset(for: state) == 0, "inside the pill, centered")
        }
        // Hovered, it grows a little instead of shrinking to the plain hover shape, so the pointer on
        // the activity stays on the notch while it waits to open.
        var hovered = state
        _ = hovered.handle(.pointerEntered)
        let grown = metrics.size(for: hovered)
        #expect(grown.width == resting.width + NotchMetrics.hoverGrowth.width && grown.height > resting.height)
        #expect(metrics.offset(for: hovered) == metrics.offset(for: state))
        _ = state.handle(.clicked)
        #expect(metrics.size(for: state) == metrics.size(for: .expanded(tab: .agents)), "open, it's an open notch")
        #expect(metrics.offset(for: state) == 0, "and centered again")
    }

    @Test(arguments: displays)
    func severalActivitiesShareTheWingsAndTheLeftStaysSmall(metrics: NotchMetrics) throws {
        guard metrics.notch != nil else { return }
        let print = Activity(
            feature: .printer, symbol: "printer.fill", title: "42 %", level: 0.42, duration: .zero,
            detail: "3 h 08 · fin 22:31", caption: "Impression")
        let claude = Activity(feature: .agents, symbol: "ellipsis", title: "p", duration: .zero, since: .now)
        let one = metrics.wings(for: [print])
        let three = metrics.wings(for: [song, print, claude])
        #expect(three.items.count == 3 && three.hidden == 0)
        #expect(three.left <= WingLayout.leftLimit, "the left leaves the menus alone")
        #expect(three.right > three.left, "the readings carry the room")
        #expect(one.right > three.right - 60, "alone, an activity says more than among others")
        let crowded = metrics.wings(for: Array(repeating: print, count: 12))
        #expect(crowded.right <= 300 + WingLayout.moreWidth + WingLayout.spacing)
        #expect(metrics.wings(for: []) == WingLayout())
    }

    @Test(arguments: ["2 waiting", "OpenNotch", "Awake"])
    func anOngoingActivitysWordsFitUncut(title: String) {
        let activity = Activity(feature: nil, symbol: "hand.raised.fill", title: title, duration: .zero)
        let wings = WingLayout.make([activity], room: 400)
        #expect(wings.right >= WingLayout.reading(of: activity, full: true), "its words fit uncut")
    }

    @Test func aCountdownMakesRoomForItsLongestReading() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let countdown = Activity(
            feature: .calendar, symbol: "video.fill", title: "Standup", duration: .zero, countdown: now + 300)
        #expect(WingLayout.reading(of: countdown, full: true) >= 40, "room for hours, so it doesn't change width")
    }

    @Test(arguments: displays)
    func aPointerPushedAgainstTheTopEdgeIsOverTheNotch(metrics: NotchMetrics) {
        let compact = metrics.size(for: .compact)
        let frame = metrics.hoverFrame(for: compact, in: metrics.panelFrame)
        #expect(frame.contains(CGPoint(x: metrics.centerX, y: metrics.screen.maxY)), "the top edge is exactly maxY")
        let below = metrics.screen.maxY - metrics.topInset - compact.height - 0.5
        #expect(!frame.contains(CGPoint(x: metrics.centerX, y: below)), "below the notch is not over it")
    }

    @Test(arguments: displays, presentations)
    func everyStateFitsInsideTheFixedPanel(metrics: NotchMetrics, presentation: NotchPresentationState) {
        let size = metrics.size(for: presentation)
        #expect(size.width <= metrics.panelFrame.width)
        #expect(size.height + metrics.topInset <= metrics.panelFrame.height)
    }

    @Test(arguments: displays)
    func statesGrowInTheRightOrder(metrics: NotchMetrics) {
        let compact = metrics.size(for: .compact)
        let hover = metrics.size(for: .hoverArmed)
        let live = metrics.size(for: .transient(song))
        let open = metrics.size(for: .expanded(tab: .media))
        let housing = metrics.housing
        #expect(compact.width <= housing.width && compact.height <= housing.height)
        #expect(hover.width > housing.width && hover.height > housing.height, "hover shows past the housing")
        if metrics.notch != nil {
            #expect(live.width > housing.width && live.height == housing.height, "its wings show beside the camera")
        } else {
            #expect(live.height == housing.height && live.width >= housing.width, "or the pill widens around it")
        }
        #expect(open.width > live.width && open.height > live.height)
    }

    /// The housing as measured on hardware: the gap between the auxiliary areas, with top corners
    /// that flare about 4 pt and bottom corners of about 8 pt when it's 32 pt tall.
    @Test(arguments: [macBookPro14, macBookPro16]) @MainActor
    func aClosedNotchHidesBehindTheCameraHousing(metrics: NotchMetrics) throws {
        let notch = try #require(metrics.notch)
        let housing = NotchShape(topRadius: notch.height / 8, bottomRadius: notch.height / 4)
            .path(in: CGRect(origin: .zero, size: notch))
        let size = metrics.size(for: .compact)
        let resting = NotchView.shape(for: .compact, on: metrics)
            .path(in: CGRect(x: (notch.width - size.width) / 2, y: 0, width: size.width, height: size.height))
        // Every Retina pixel the closed notch covers, around and under the housing, must be hidden.
        var showing: [CGPoint] = []
        for x in stride(from: -19.75, to: notch.width + 20, by: 0.5) {
            for y in stride(from: 0.25, to: notch.height + 10, by: 0.5) {
                let pixel = CGPoint(x: x, y: y)
                if resting.contains(pixel), !housing.contains(pixel) { showing.append(pixel) }
            }
        }
        #expect(showing.isEmpty, "shows past the housing at \(showing.prefix(4))")
        #expect(resting.contains(CGPoint(x: notch.width / 2, y: 1)), "and it's still there to hover over")
    }

    @Test(arguments: displays)
    func everyResizeFitsInsideTheFixedPanel(metrics: NotchMetrics) {
        for chosen in [NotchPreferences.minimumExpandedSize, NotchPreferences.maximumExpandedSize] {
            let size = metrics.size(for: .expanded(tab: .media), expanded: chosen)
            let panel = metrics.panelFrame
            #expect(size.width <= panel.width && size.height + metrics.topInset <= panel.height)
        }
    }

    @Test func theChosenSizeIsUsedButLeavesRoomBesideTheNotch() {
        #expect(macBookPro14.size(for: .pinned(tab: .notes), expanded: CGSize(width: 600, height: 380)).width == 600)
        let tiny = macBookPro14.size(for: .expanded(tab: .media), expanded: CGSize(width: 100, height: 300))
        #expect(tiny.width == macBookPro14.housing.width + 80)
    }

    @Test func theNotchIsTheGapBetweenTheAuxiliaryAreas() {
        #expect(macBookPro14.notch == CGSize(width: 185, height: 32))
        #expect(macBookPro14.centerX == 755.5, "half a point left of the display's center")
        #expect(external.centerX == external.screen.midX)
        #expect(macBookPro14.topInset == 0)
    }

    @Test func notchlessDisplaysGetAFloatingPill() {
        #expect(external.notch == nil)
        #expect(external.size(for: .compact) == NotchMetrics.pill)
        #expect(external.topInset == NotchMetrics.pillInset)
    }

    @Test func aDisplayWithoutANotchCanHaveOneDrawnInsideItsMenuBar() {
        #expect(externalWithNotch.notch == CGSize(width: 185, height: 24))
        #expect(externalWithNotch.topInset == 0, "flush with the top edge, like a real one")
        #expect(externalWithNotch.size(for: .compact) == CGSize(width: 185, height: 23), "inside the menu bar")
        #expect(externalWithNotch.centerX == externalWithNotch.screen.midX)
        let real = NotchMetrics(
            screen: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
            left: CGRect(x: 0, y: 950, width: 663, height: 32), right: CGRect(x: 848, y: 950, width: 664, height: 32),
            standIn: CGSize(width: 100, height: 20))
        #expect(real.notch == CGSize(width: 185, height: 32), "a real notch wins over a stand-in")
    }

    @Test func insetsWithoutAuxiliaryAreasAreNotANotch() {
        let metrics = NotchMetrics(
            screen: CGRect(x: 0, y: 0, width: 1440, height: 900), safeAreaTop: 24, left: nil, right: nil)
        #expect(metrics.notch == nil)
    }
}

struct NotchShapeTests {
    private let rect = CGRect(x: 0, y: 0, width: 200, height: 40)

    @Test func theNotchOutlineIsFlushWithTheTopAndRoundedBelow() {
        let path = NotchShape(topRadius: 6, bottomRadius: 10).path(in: rect)
        let bounds = path.boundingRect
        #expect(abs(bounds.minY) < 0.01 && abs(bounds.maxY - 40) < 0.01)
        #expect(abs(bounds.minX) < 0.01 && abs(bounds.maxX - 200) < 0.01)
        #expect(path.contains(CGPoint(x: 4, y: 0.5)), "top corners flare out along the top edge")
        #expect(!path.contains(CGPoint(x: 1, y: 20)), "below the flare the sides are inset")
        #expect(!path.contains(CGPoint(x: 7, y: 39.5)), "bottom corners are rounded")
        #expect(path.contains(CGPoint(x: 100, y: 20)))
    }

    @Test func aFloatingOutlineIsACapsule() {
        let path = NotchShape(topRadius: 0, bottomRadius: 100, flushTop: false).path(in: rect)
        #expect(path.contains(CGPoint(x: 100, y: 20)))
        #expect(!path.contains(CGPoint(x: 1, y: 1)), "no square corners")
    }
}

/// A MacBook Pro whose display has a camera island instead of a notch, as measured: the gap between
/// the auxiliary areas is 59 pt, the island is as wide, 31 pt tall, 8.5 pt below the top edge.
private let islandMac = NotchMetrics(
    screen: CGRect(x: 0, y: 0, width: 1736, height: 1133), safeAreaTop: 40,
    left: CGRect(x: 0, y: 1093, width: 838.5, height: 40), right: CGRect(x: 897.5, y: 1093, width: 838.5, height: 40))

struct IslandDisplayTests {
    @Test func aNarrowGapIsAnIslandThatFloatsUnderTheTopEdge() throws {
        let island = try #require(islandMac.notch)
        #expect(islandMac.floating && island == CGSize(width: 59, height: 31))
        #expect(islandMac.topInset == NotchMetrics.islandTop && !macBookPro14.floating)
        #expect(abs(islandMac.centerX - 868) < 0.001)
    }

    @Test func activitiesSitBesideTheIslandAndNeverOverIt() throws {
        let island = try #require(islandMac.notch)
        let print = Activity(
            feature: .printer, symbol: "printer.fill", title: "42 %", level: 0.42, duration: .zero, caption: "Impression")
        var state = NotchState()
        _ = state.handle(.show)
        _ = state.handle(.setOngoings([print]))
        let wings = islandMac.wings(for: [print])
        let size = islandMac.size(for: state)
        #expect(size.height == island.height && size.width == island.width + islandMac.wingGap + wings.span)
        let shape = NotchView.shape(for: state.presentation, resting: true, on: islandMac, wings: wings)
        #expect(!shape.flushTop && shape.gapStart == wings.left)
        #expect(shape.gapEnd == wings.left + island.width + islandMac.wingGap, "the island's own room is left free")
        // The panel holds the shape, with the island's distance from the top.
        #expect(size.width <= islandMac.panelFrame.width && size.height + islandMac.topInset <= islandMac.panelFrame.height)
        let open = NotchView.shape(for: .expanded(tab: .media), on: islandMac)
        #expect(!open.flushTop && open.gapEnd == 0, "open, one pill hung from the island's height")
    }

    @Test func theIslandsWingsAreCompactAndEvenSoTheCameraStaysCentered() {
        let print = Activity(feature: .printer, symbol: "printer.fill", title: "42 %", level: 0.42, duration: .zero)
        let song = Activity(feature: .media, symbol: "music.note", title: "Song", duration: .zero)
        var state = NotchState()
        _ = state.handle(.show)
        for set in [[print], [song, print]] {
            _ = state.handle(.setOngoings(set))
            let wings = islandMac.wings(for: set)
            #expect(wings.compact && wings.left == wings.right)
            #expect(islandMac.offset(for: state) == 0)
            #expect(wings.span < 160, "an island's wings stay out of the menu bar's way")
        }
    }
}
