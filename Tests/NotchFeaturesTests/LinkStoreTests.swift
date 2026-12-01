// SPDX-License-Identifier: MIT
import AppKit
import Foundation
import Testing

@testable import NotchFeatures

@MainActor
struct LinkStoreTests {
    @Test func onlyWebAddressesAreKept() {
        #expect(LinkStore.address(" gravisterie.be ") == "https://gravisterie.be")
        #expect(LinkStore.address("http://example.org/a?b=1") == "http://example.org/a?b=1")
        for bad in ["", "bonjour", "deux mots.be", "javascript:alert(1)", "file:///etc/passwd", "mailto:a@b.be"] {
            #expect(LinkStore.address(bad) == nil, "\(bad)")
        }
    }

    @Test func linksAreSavedEditedMovedAndCopied() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "links-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let board = NSPasteboard(name: .init("links-\(UUID())"))
        let store = LinkStore(storeURL: url, pasteboard: board)
        #expect(store.save(title: "Site", url: "exemple.be", group: "Marque"))
        #expect(store.save(title: "", url: "https://www.instagram.com/x", group: "Marque"))
        #expect(!store.save(title: "x", url: "pas une adresse", group: ""))
        #expect(store.links.map(\.title) == ["Site", "instagram.com"])
        store.move(store.links[1], by: -1)
        store.copy(group: "Marque")
        #expect(board.string(forType: .string) == "https://www.instagram.com/x\nhttps://exemple.be")
        store.save(title: "Boutique", url: "exemple.be/boutique", group: "", id: store.links[1].id)
        let again = LinkStore(storeURL: url, pasteboard: board)
        #expect(again.links == store.links && again.groups == ["", "Marque"])
        // A file that can't be read is left as it is.
        try Data("oops".utf8).write(to: url)
        let broken = LinkStore(storeURL: url, pasteboard: board)
        broken.save(title: "n", url: "exemple.be", group: "")
        #expect(try String(contentsOf: url, encoding: .utf8) == "oops")
    }
}
