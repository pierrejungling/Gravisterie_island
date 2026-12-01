// SPDX-License-Identifier: MIT
import CoreGraphics
import Testing

@testable import NotchCore
@testable import NotchSurface

struct LiveRowTests {
    private func activity(_ feature: FeatureID, _ title: String = "12:00") -> Activity {
        Activity(feature: feature, symbol: "timer", title: title, duration: .seconds(1))
    }
    private let print = Activity(feature: .printer, symbol: "printer.fill", title: "42 %", level: 0.42, duration: .seconds(1))
    private let song = Activity(feature: .media, symbol: "music.note", title: "Titre", duration: .seconds(1))

    @Test func thePillGrowsWithEachActivityAndKeepsTheirPlaces() {
        let one = LiveRowLayout.fit([print], in: 1100)
        let three = LiveRowLayout.fit([activity(.timer), print, song], in: 1100)
        #expect(three.shown.map(\.feature) == [.media, .printer, .timer] && three.hidden == 0)
        #expect(three.width > one.width)
    }

    @Test func whatDoesNotFitIsCountedAndTheMostUrgentStays() {
        let row = LiveRowLayout.fit([activity(.timer), print, song, activity(.calendar)], in: 320)
        #expect(row.shown.contains { $0.feature == .timer } && row.hidden > 0 && row.width <= 320)
    }

    @Test func pointingAtABubbleOpensItsTab() {
        var state = NotchState()
        _ = state.handle(.show)
        _ = state.handle(.setOngoings([activity(.timer), print]))
        #expect(state.restingActivities.count == 2 && state.restingActivity?.feature == .timer)
        _ = state.handle(.point(.printer))
        _ = state.handle(.pointerEntered)
        #expect(state.lastTab == .printer)
        _ = state.handle(.point(.timer))
        _ = state.handle(.deadline(.hoverDwell))
        #expect(state.presentation.openTab == .timer && state.pointed == nil, "nothing stays pointed once open")
    }
}
