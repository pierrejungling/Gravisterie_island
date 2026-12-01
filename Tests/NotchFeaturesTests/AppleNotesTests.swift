// SPDX-License-Identifier: MIT
import Foundation
import Testing

@testable import NotchFeatures

struct AppleNoteTextTests {
    @Test func plainNotesRoundTripAndKeepTheirTitleStyle() throws {
        let html = "<div><b><span style=\"font-size: 24px\">Liste d'atelier</span></b></div>\n<div><br></div>\n<div>Bois &amp; colle &lt;3</div>\n"
        let note = try #require(AppleNoteText(html: html))
        #expect(note.text == "Liste d'atelier\n\nBois & colle <3")
        #expect(AppleNoteText.compact(note.html(for: note.text)) == AppleNoteText.compact(html))
        let heading = try #require(AppleNoteText(html: "<div><h1>Titre</h1></div><div>a</div>"))
        #expect(heading.html(for: "Autre\nb") == "<div><h1>Autre</h1></div>\n<div>b</div>")
        #expect(AppleNoteText(html: "")?.text == "")
    }

    @Test(arguments: [
        "<div>Courses</div><ul><li>Lait</li></ul>",
        "<div>Photo</div><div><img src=\"data:image/png;base64,AAA\"></div>",
        "<div>Un mot <b>en gras</b></div>",
        "<div>Titre</div><div><b>gras seul</b></div>",
        "<div><a href=\"https://example.org\">lien</a></div>",
        "<div>x</div><object><table><tbody><tr><td>1</td></tr></tbody></table></object>",
        "<div><font face=\"Courier\">code</font></div>",
        "<h1>sans bloc</h1>",
    ])
    func anythingRicherIsReadOnly(_ html: String) {
        #expect(AppleNoteText(html: html) == nil)
    }
}

@MainActor
struct AppleNotesStoreTests {
    /// Stands in for Notes: one plain note, and a record of what was asked.
    private final class Fake: @unchecked Sendable {
        var body = "<div>Un</div>"
        var modified = 100.0
        var calls: [[String]] = []

        var bridge: AppleNotesBridge {
            AppleNotesBridge { [self] script, arguments in
                calls.append(arguments)
                func json(_ value: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: value) }
                switch script {
                case AppleNotesBridge.list:
                    return Data(#"[{"id":"n1","name":"Un","folder":"Notes","modified":100,"locked":false}]"#.utf8)
                case AppleNotesBridge.read:
                    return try json(["locked": false, "body": body, "text": "Un", "attachments": [Any](), "modified": modified])
                case AppleNotesBridge.write:
                    if abs(Double(arguments[2])! - modified) > 0.5 { return try json(["conflict": true]) }
                    body = arguments[1]
                    modified += 10
                    return try json(["conflict": false, "modified": modified])
                case AppleNotesBridge.create:
                    return try json(["id": "n2", "modified": 500])
                default: return Data()
                }
            }
        }
    }

    private let folder = FileManager.default.temporaryDirectory.appending(path: "notes-\(UUID())")

    private func store(_ fake: Fake) throws -> AppleNotes {
        AppleNotes(bridge: fake.bridge, defaults: try #require(UserDefaults(suiteName: "n-\(UUID())")), backups: folder)
    }

    @Test func editingWritesBackAfterKeepingTheOriginal() async throws {
        let fake = Fake()
        let notes = try store(fake)
        await notes.refresh()
        #expect(notes.connected && notes.visible.map(\.name) == ["Un"])
        await notes.choose(notes.visible[0])
        notes.type("Un\nDeux")
        await notes.flush()
        #expect(fake.body == "<div>Un</div>\n<div>Deux</div>" && notes.saving == .saved)
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(kept.count == 1)
        #expect(try String(contentsOf: folder.appending(path: kept[0]), encoding: .utf8) == "<div>Un</div>")
    }

    @Test func aChangeMadeElsewhereIsNeverOverwritten() async throws {
        let fake = Fake()
        let notes = try store(fake)
        await notes.refresh()
        await notes.choose(notes.visible[0])
        fake.body = "<div>Depuis l'iPhone</div>"
        fake.modified = 300
        notes.type("Ma version")
        await notes.flush()
        #expect(notes.saving == .conflict && fake.body == "<div>Depuis l'iPhone</div>")
        await notes.keepAsNewNote()
        #expect(fake.calls.last == ["<div>Ma version</div>"] && notes.open?.id == "n2")
    }

    @Test func aNewNoteIsCreatedOnceThereIsSomethingInIt() async throws {
        let fake = Fake()
        let notes = try store(fake)
        await notes.newNote()
        notes.type("   ")
        await notes.flush()
        #expect(fake.calls.isEmpty)
        notes.type("Idée\n<b>")
        await notes.flush()
        #expect(fake.calls == [["<div>Idée</div>\n<div>&lt;b&gt;</div>"]] && notes.open?.id == "n2")
    }

    @Test func aRicherNoteCannotBeTypedOver() async throws {
        let fake = Fake()
        fake.body = "<div>Courses</div><ul><li>Lait</li></ul>"
        let notes = try store(fake)
        await notes.refresh()
        await notes.choose(notes.visible[0])
        notes.type("écrasé")
        await notes.flush()
        #expect(notes.open?.readOnlyReason != nil && fake.body.contains("<ul>"))
    }
}

struct AppleNotePageTests {
    @Test func typedAddressesBecomeLinksAndExistingOnesStay() {
        let html = #"<div>Voir https://example.org/a?x=1 et <a href="https://example.org/b">https://example.org/b</a></div><img src="data:image/png;base64,AAAA">"#
        let linked = AppleNotePage.linked(html)
        #expect(linked.contains(#"<a href="https://example.org/a?x=1">https://example.org/a?x=1</a>"#))
        #expect(linked.components(separatedBy: "<a ").count == 3)
        #expect(linked.contains(#"<img src="data:image/png;base64,AAAA">"#))
    }

    @Test func thePageFetchesNothingAndOnlySafeLinksOpen() throws {
        let page = AppleNotePage.document("<div>x</div>", ink: "#fff", accent: "#f00")
        #expect(page.contains("default-src 'none'"))
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "x-apple-reminder://1"] {
            #expect(!AppleNotePage.opens(try #require(URL(string: bad))), "\(bad)")
        }
    }

    @MainActor @Test func aListSaysItsTicksAreMissing() {
        #expect(AppleNotes.reason(for: "<ul><li>a</li></ul>").contains("puces"))
        #expect(!AppleNotes.reason(for: "<div><b>a</b></div>").contains("puces"))
    }
}
