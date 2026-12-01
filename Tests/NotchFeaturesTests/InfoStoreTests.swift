// SPDX-License-Identifier: MIT
import AppKit
import Testing

@testable import NotchFeatures

@MainActor
struct InfoStoreTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "infos-\(UUID()).json")
    private let pasteboard = NSPasteboard(name: .init("infos-\(UUID())"))

    @Test func infosAreKeptAndCopiedAloneOrByGroup() {
        let store = InfoStore(storeURL: file, pasteboard: pasteboard)
        #expect(!store.save(title: "TVA", value: "  ", group: ""))
        #expect(store.save(title: "TVA", value: " BE0000000000 ", group: "Atelier"))
        #expect(store.save(title: "", value: "Rue Exemple 1", group: "Atelier"))
        store.copy(store.infos[0])
        #expect(pasteboard.string(forType: .string) == "BE0000000000")
        store.copy(group: "Atelier")
        #expect(pasteboard.string(forType: .string) == "TVA : BE0000000000\nInfo : Rue Exemple 1")
        #expect(InfoStore(storeURL: file, pasteboard: pasteboard).infos == store.infos)
    }

    @Test func anUnreadableFileIsLeftAlone() throws {
        try Data("pas du json".utf8).write(to: file)
        let store = InfoStore(storeURL: file, pasteboard: pasteboard)
        store.save(title: "TVA", value: "BE0000000000", group: "")
        #expect(try String(contentsOf: file, encoding: .utf8) == "pas du json")
    }
}
