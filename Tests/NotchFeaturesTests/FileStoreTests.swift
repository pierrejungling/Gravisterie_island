// SPDX-License-Identifier: MIT
import AppKit
import Testing

@testable import NotchFeatures

@MainActor
struct FileStoreTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "library-\(UUID())")
    private let pasteboard = NSPasteboard(name: .init("library-\(UUID())"))

    private func original(_ name: String, in folder: String = "a") throws -> URL {
        let directory = root.appending(path: "originals/\(folder)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name)
        try Data(name.utf8).write(to: url)
        return url
    }

    @Test func versionsAreCopiedInOrderedAndCopiedByChoice() throws {
        let store = FileStore(folder: root.appending(path: "library"), pasteboard: pasteboard)
        let svg = try original("logo.svg")
        let png = try original("logo.png")
        let other = try original("logo.png", in: "b")
        #expect(store.save(title: "Logo", group: "Atelier", adding: [svg, png, other]))
        let file = try #require(store.files.first)
        #expect(file.versions == ["logo 2.png", "logo.png", "logo.svg"] || file.versions == ["logo.png", "logo 2.png", "logo.svg"])
        #expect(FileStore.label("logo.svg", among: file.versions) == "SVG")
        #expect(FileStore.label("logo.png", among: file.versions) == "PNG · logo")
        store.choose("logo.svg", for: file)
        store.copy(store.files[0])
        let copied = try #require(pasteboard.string(forType: .fileURL).flatMap(URL.init(string:)))
        #expect(copied.lastPathComponent == "logo.svg" && copied.path.hasPrefix(root.appending(path: "library").path))
        #expect(FileManager.default.fileExists(atPath: svg.path), "the original stays where it was")
        #expect(FileStore(folder: root.appending(path: "library"), pasteboard: pasteboard).files == store.files)
    }

    @Test func aFileKeepsAtLeastOneVersion() throws {
        let store = FileStore(folder: root.appending(path: "library"), pasteboard: pasteboard)
        #expect(!store.save(title: "Vide", group: ""))
        #expect(store.save(title: "", group: "", adding: [try original("devis.pdf")]))
        #expect(store.files[0].title == "devis")
        #expect(!store.save(title: "devis", group: "", removing: ["devis.pdf"], id: store.files[0].id))
        #expect(FileManager.default.fileExists(atPath: store.url("devis.pdf", of: store.files[0]).path))
    }

    @Test func aDraggedLinkCarriesItsTextToo() {
        let payload = DragPayload.link("https://example.org")
        let types = payload.writer.writableTypes(for: pasteboard)
        #expect(types.contains(.string) && types.contains(.URL))
    }
}
