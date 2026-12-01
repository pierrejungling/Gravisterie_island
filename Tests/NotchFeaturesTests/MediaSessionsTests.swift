// SPDX-License-Identifier: MIT
import Foundation
import Testing

@testable import NotchFeatures

struct MediaSessionsTests {
    private func session(_ id: String, app: String? = nil, playing: Bool, active: Bool) -> MediaSession {
        MediaSession(
            id: id, app: app ?? id, name: id, title: "t", artist: "", playing: playing, active: active, artwork: "")
    }

    @Test func onlyTheActiveSessionAndScriptablePlayersAreWorkedFromHere() {
        #expect(
            session("com.apple.WebKit.GPU", app: "com.apple.Safari", playing: true, active: true).control
                == .browser(.safari))
        #expect(session("com.apple.Music", playing: true, active: true).control == .system)
        #expect(session("com.apple.Music", playing: false, active: false).control == .script(.music))
        #expect(
            session("com.apple.WebKit.GPU", app: "com.apple.Safari", playing: false, active: false).control
                == .browser(.safari))
        #expect(session("org.videolan.vlc", playing: false, active: false).control == .openOnly)
    }

    @Test func theActiveOneIsWhatTheAdapterReports() {
        let list = [session("com.apple.Music", playing: false, active: true), session("x", playing: false, active: false)]
        let marked = MediaSession.marking(list, active: NowPlaying(title: "t", isPlaying: false, appBundleID: "x"))
        #expect(marked.filter(\.active).map(\.id) == ["x"])
        #expect(MediaSession.marking(list, active: nil).allSatisfy { !$0.active })
    }

    @Test func aBrowserTabIsFoundByItsTitleAndNeverByTextInAScript() {
        let listing = "1\t2\tOther video\n2\t5\t3 Mac Apps you're missing - YouTube\n"
        let found = BrowserPlayer.match(listing, title: "3 Mac Apps you're missing")
        #expect(found?.window == 2 && found?.tab == 5)
        #expect(BrowserPlayer.match(listing, title: "Nothing like it") == nil)
        #expect(BrowserPlayer.match(listing, title: "") == nil)
        // The scripts are fixed text: only window, tab, and a formatted number are added.
        #expect(BrowserPlayer.script(for: .seek(.nan)).contains("e.currentTime=0.00"))
        for action in [BrowserPlayer.Action.playPause, .forward, .back, .seek(12.5)] {
            let script = BrowserPlayer.script(for: action)
            #expect(!script.contains("\"") && !script.contains("\\"), "safe inside an AppleScript string")
        }
        #expect(!BrowserPlayer.probe.contains("\""))
        // `tab` inside a browser's tell block is a tab object: it must never be used as a separator.
        #expect(!BrowserPlayer.safari.listScript.contains("& tab &"))
        #expect(BrowserPlayer.outcome(ofError: "execution error: -1743") == .denied)
        #expect(BrowserPlayer.outcome(ofError: "You must enable 'Allow JavaScript from Apple Events'") == .scriptsOff)
    }

    @Test func musicComesFirstUnlessAnotherIsPicked() {
        let safari = session("com.apple.WebKit.GPU", app: "com.apple.Safari", playing: true, active: true)
        let music = session("com.apple.Music", playing: false, active: false)
        #expect(MediaSession.chosen(in: [safari, music], picked: nil) == music)
        #expect(MediaSession.chosen(in: [safari, music], picked: safari.id) == safari)
        #expect(MediaSession.chosen(in: [safari, music], picked: "gone") == music)
        #expect(MediaSession.chosen(in: [safari], picked: nil) == nil)
        #expect([safari, music].sorted(by: MediaSession.chipOrder) == [music, safari])
    }

    @Test func theListReadsTheHelpersJSONPlayingFirst() throws {
        let json = #"[{"id":"b","app":"b","name":"B","title":"two","artist":"","playing":false,"active":true,"artwork":""},{"id":"a","app":"a","name":"A","title":"one","artist":"x","playing":true,"active":false,"artwork":""}]"#
        let sessions = try #require(SessionsHelper.parse(Data(json.utf8)))
        #expect(sessions.map(\.id) == ["a", "b"])
        #expect(SessionsHelper.parse(Data("oops".utf8)) == nil)
    }
}
