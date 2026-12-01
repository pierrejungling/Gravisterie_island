// SPDX-License-Identifier: MIT
import Testing

@testable import NotchMixer

struct PreferredMicrophoneTests {
    private func mic(_ uid: String, _ name: String) -> PreferredMicrophone.Microphone {
        .init(uid: uid, name: name)
    }

    @Test func thePreferredOneIsFoundEvenOnAnotherPort() {
        let razer = mic("usb:1", "Razer Seiren V3 Mini")
        let builtIn = mic("builtin", "Micro MacBook Pro")
        #expect(PreferredMicrophone.match(razer, in: [builtIn, razer]) == razer)
        let moved = mic("usb:2", "Razer Seiren V3 Mini")
        #expect(PreferredMicrophone.match(razer, in: [builtIn, moved]) == moved)
        #expect(PreferredMicrophone.match(razer, in: [builtIn]) == nil, "away: macOS keeps its own choice")
        #expect(PreferredMicrophone.match(nil, in: [builtIn]) == nil)
    }
}
