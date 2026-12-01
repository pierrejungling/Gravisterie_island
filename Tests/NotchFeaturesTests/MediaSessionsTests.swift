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

    @Test func theOnePlayingLeadsAndMusicWinsATie() {
        let safari = session("com.apple.WebKit.GPU", app: "com.apple.Safari", playing: true, active: true)
        let music = session("com.apple.Music", playing: false, active: false)
        #expect(MediaSession.chosen(in: [safari, music], picked: nil) == safari, "the one playing, not the paused one")
        #expect(MediaSession.chosen(in: [safari, music], picked: music.id) == music)
        #expect(MediaSession.chosen(in: [safari, music], picked: "gone") == safari)
        var idle = safari
        idle.playing = false
        #expect(MediaSession.chosen(in: [idle, music], picked: nil) == music, "Music when nothing has played")
        #expect(MediaSession.chosen(in: [idle], picked: nil) == nil)
        #expect([safari, music].sorted(by: MediaSession.chipOrder) == [music, safari])
        // Whatever plays leads; Music only wins when both do.
        var still = music
        still.playing = false
        var video = safari
        video.playing = true
        #expect(MediaSession.chosen(in: [still, video], picked: nil) == video)
        #expect(MediaSession.chosen(in: [still, video], picked: still.id) == still)
        var both = music
        both.playing = true
        #expect(MediaSession.chosen(in: [video, both], picked: nil) == both)
        // Pausing the video leaves the player on it.
        video.playing = false
        #expect(MediaSession.chosen(in: [still, video], picked: nil, heard: .init(id: video.id, app: video.app)) == video)
        #expect(MediaSession.chosen(in: [still, video], picked: nil, heard: .init(app: video.app)) == video)
    }

    @Test func onlyARealYouTubeAddressGivesAThumbnail() {
        #expect(VideoCover.youTubeID(in: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=12") == "dQw4w9WgXcQ")
        #expect(VideoCover.youTubeID(in: "https://youtu.be/dQw4w9WgXcQ") == "dQw4w9WgXcQ")
        #expect(VideoCover.youTubeID(in: "https://www.youtube.com/shorts/dQw4w9WgXcQ") == "dQw4w9WgXcQ")
        for bad in [
            "https://evil.example/watch?v=dQw4w9WgXcQ", "https://youtube.com.evil.example/watch?v=dQw4w9WgXcQ",
            "http://www.youtube.com/watch?v=dQw4w9WgXcQ", "https://www.youtube.com/watch?v=../../x",
            "https://www.youtube.com/watch?v=short", "https://www.youtube.com/",
        ] {
            #expect(VideoCover.youTubeID(in: bad) == nil, "\(bad)")
        }
        let listing = "https://example.org/\tMy video\nhttps://youtu.be/dQw4w9WgXcQ\t(3) My video - YouTube\n"
        #expect(VideoCover.video(in: listing, title: "My video") == "dQw4w9WgXcQ")
        #expect(VideoCover.video(in: listing, title: "") == nil)
        #expect(!VideoCover.listScript(.safari).contains("& tab &"))
    }

    @Test func withNoSystemPlayerWhatPlaysStandsIn() {
        let safari = session("com.apple.Safari", playing: true, active: false)
        let music = session("com.apple.Music", playing: true, active: false)
        #expect(MediaSession.standIn(in: [safari, music], showing: nil) == music)
        let paused = session("com.apple.Music", playing: false, active: false)
        #expect(MediaSession.standIn(in: [safari, paused], showing: nil) == safari)
        #expect(MediaSession.standIn(in: [paused], showing: "t") == paused, "what was shown stays, paused")
        #expect(MediaSession.standIn(in: [paused], showing: nil) == nil, "an old pause isn't brought up")
    }

    @Test func theListReadsTheHelpersJSONPlayingFirst() throws {
        let json = #"[{"id":"b","app":"b","name":"B","title":"two","artist":"","playing":false,"active":true,"artwork":""},{"id":"a","app":"a","name":"A","title":"one","artist":"x","playing":true,"active":false,"artwork":""}]"#
        let sessions = try #require(SessionsHelper.parse(Data(json.utf8)))
        #expect(sessions.map(\.id) == ["a", "b"])
        #expect(SessionsHelper.parse(Data("oops".utf8)) == nil)
    }
}
