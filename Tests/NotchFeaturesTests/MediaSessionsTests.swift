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
        #expect(session("com.apple.WebKit.GPU", app: "com.apple.Safari", playing: true, active: true).control == .system)
        #expect(session("com.apple.Music", playing: false, active: false).control == .script(.music))
        #expect(
            session("com.apple.WebKit.GPU", app: "com.apple.Safari", playing: false, active: false).control
                == .openOnly)
    }

    @Test func theActiveOneIsWhatTheAdapterReports() {
        let list = [session("com.apple.Music", playing: false, active: true), session("x", playing: false, active: false)]
        let marked = MediaSession.marking(list, active: NowPlaying(title: "t", isPlaying: false, appBundleID: "x"))
        #expect(marked.filter(\.active).map(\.id) == ["x"])
        #expect(MediaSession.marking(list, active: nil).allSatisfy { !$0.active })
    }

    @Test func theListReadsTheHelpersJSONPlayingFirst() throws {
        let json = #"[{"id":"b","app":"b","name":"B","title":"two","artist":"","playing":false,"active":true,"artwork":""},{"id":"a","app":"a","name":"A","title":"one","artist":"x","playing":true,"active":false,"artwork":""}]"#
        let sessions = try #require(SessionsHelper.parse(Data(json.utf8)))
        #expect(sessions.map(\.id) == ["a", "b"])
        #expect(SessionsHelper.parse(Data("oops".utf8)) == nil)
    }
}
