// SPDX-License-Identifier: MIT
import Foundation
import Testing

@testable import NotchFeatures

@MainActor
struct QuickStartTests {
    private func fresh() -> (QuickStarts, UserDefaults) {
        let defaults = UserDefaults(suiteName: "QuickStart.\(UUID().uuidString)")!
        return (QuickStarts(defaults: defaults), defaults)
    }

    @Test func aMusicLinkOpensInTheMusicApp() throws {
        let https = "https://music.apple.com/be/station/pierre-jungling-s-station/ra.u-abc123"
        let url = try #require(QuickStarts.musicURL(from: " \(https) \n"))
        #expect(url.scheme == "music" && url.host == "music.apple.com" && url.path.hasSuffix("ra.u-abc123"))
        #expect(QuickStarts.musicURL(from: "https://example.com/x") == nil && QuickStarts.musicURL(from: "salut") == nil)
        #expect(QuickStarts.title(forLink: url) == "Pierre Jungling S Station")
        let playlist = try #require(URL(string: "music://music.apple.com/be/playlist/decouverte/pl.1234"))
        #expect(QuickStarts.title(forLink: playlist) == "Decouverte")
    }

    @Test func aPlaylistNameCannotBreakOutOfItsQuotes() {
        #expect(QuickStarts.quoted(#"Soirée "chill" \ 2"#) == #""Soirée \"chill\" \\ 2""#)
        let item = QuickStart(title: "Découverte", kind: .playlist, value: #"a"b"#)
        #expect(QuickStarts.script(for: item) == #"play playlist "a\"b""#)
        #expect(QuickStarts.script(for: .resume) == "play")
    }

    @Test func buttonsAreKeptNeverDuplicatedAndResumeStays() throws {
        let (quick, defaults) = fresh()
        #expect(quick.items == [.resume])
        quick.add(QuickStart(title: "Découverte", kind: .playlist, value: "Découverte"))
        quick.add(QuickStart(title: "Encore", kind: .playlist, value: "Découverte"))
        #expect(quick.items.count == 2, "the same playlist twice is one button")
        #expect(QuickStarts(defaults: defaults).items == quick.items, "kept between launches")
        quick.remove(.resume)
        #expect(quick.items.count == 2, "Lire can't be removed")
        quick.remove(try #require(quick.items.last))
        #expect(quick.items == [.resume])
    }

    @Test func aCopiedLinkBecomesAButton() {
        let (quick, _) = fresh()
        #expect(!quick.addCopiedLink(from: "pas un lien") && quick.note != nil)
        #expect(quick.addCopiedLink(from: "https://music.apple.com/be/station/ma-station/ra.u-1") && quick.note == nil)
        #expect(quick.items.last?.kind == .link && quick.items.last?.title == "Ma Station")
    }
}
