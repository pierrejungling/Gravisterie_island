// SPDX-License-Identifier: MIT
import CryptoKit
import Foundation
import NotchCore
import Observation

/// A note as the list shows it.
struct AppleNote: Identifiable, Hashable, Decodable, Sendable {
    var id: String
    var name: String
    var folder: String
    /// Seconds since 1970.
    var modified: Double
    var locked: Bool
}

/// What a note carries besides its text, such as a link's card or a file.
struct AppleAttachment: Hashable, Decodable, Sendable {
    var name: String?
    var url: String?
}

/// Talks to Apple's Notes with fixed scripts; what a note holds travels only as arguments, never as
/// script text. macOS asks the user, once, to let the island control Notes.
struct AppleNotesBridge: Sendable {
    enum Failure: Error, Equatable {
        case notAllowed, missing, failed(String)
    }

    var run: @Sendable (_ script: String, _ arguments: [String]) async throws -> Data

    static let live = AppleNotesBridge { script, arguments in
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/osascript")
            process.arguments = ["-l", "JavaScript", "-e", script] + arguments
            let output = Pipe()
            let errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            try process.run()
            // Notes can take a while on a large library, or while macOS asks for permission.
            let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: watchdog)
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let problem = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            watchdog.cancel()
            guard process.terminationStatus == 0 else {
                if problem.contains("-1743") { throw Failure.notAllowed }
                if problem.contains("-1728") { throw Failure.missing }
                throw Failure.failed(problem.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return data
        }.value
    }

    // MARK: Scripts

    /// Every note outside the trash, read a folder at a time: one question per property, not per note.
    static let list = """
        function run() {
            const app = Application('Notes'), found = [];
            for (const folder of app.folders()) {
                const name = folder.name();
                if (['Recently Deleted', 'Suppressions récentes', 'Supprimés récemment'].includes(name)) continue;
                const notes = folder.notes, ids = notes.id();
                if (!ids.length) continue;
                const names = notes.name(), dates = notes.modificationDate(), locked = notes.passwordProtected();
                ids.forEach((id, i) => found.push({
                    id: id, name: names[i], folder: name, modified: dates[i].getTime() / 1000, locked: locked[i]
                }));
            }
            return JSON.stringify(found);
        }
        """

    static let read = """
        function run(argv) {
            const note = Application('Notes').notes.byId(argv[0]);
            if (note.passwordProtected()) return JSON.stringify({locked: true});
            const carried = [];
            for (let i = 0; i < note.attachments.length; i++) {
                const one = note.attachments[i], found = {};
                try { found.name = one.name(); } catch (e) {}
                try { found.url = one.url(); } catch (e) {}
                carried.push(found);
            }
            return JSON.stringify({
                locked: false, body: note.body(), text: note.plaintext(), attachments: carried,
                modified: note.modificationDate().getTime() / 1000
            });
        }
        """

    static let create = """
        function run(argv) {
            const app = Application('Notes');
            const note = app.Note({body: argv[0]});
            app.defaultAccount.defaultFolder.notes.push(note);
            return JSON.stringify({id: note.id(), modified: note.modificationDate().getTime() / 1000});
        }
        """

    /// Writes only over the version that was read: anything newer, say from the iPhone, stays.
    static let write = """
        function run(argv) {
            const note = Application('Notes').notes.byId(argv[0]);
            if (Math.abs(note.modificationDate().getTime() / 1000 - Number(argv[2])) > 0.5 || note.attachments.length)
                return JSON.stringify({conflict: true});
            note.body = argv[1];
            return JSON.stringify({conflict: false, modified: note.modificationDate().getTime() / 1000});
        }
        """

    static let show = """
        function run(argv) {
            const app = Application('Notes');
            app.activate();
            app.show(app.notes.byId(argv[0]));
        }
        """
}

/// The note open in the island.
struct OpenAppleNote: Equatable {
    /// Nil for a new note not written yet.
    var id: String?
    var draft: String
    /// How to write it back; nil makes it read-only.
    var format: AppleNoteText?
    /// The text as last known in Notes.
    var saved: String
    var modified: Double = 0
    /// The body as it was read, kept until the first change is written.
    var original: String?
    var readOnlyReason: String?
    /// The note as Notes wrote it, to show it with its styles and pictures.
    var body = ""
    var attachments: [AppleAttachment] = []
}

/// Apple's Notes, with their iCloud sync, in the Notes tab.
@MainActor
@Observable
final class AppleNotes {
    enum Saving: Equatable {
        case clean, pending, saving, saved
        /// Changed elsewhere since it was opened: nothing was overwritten.
        case conflict
    }

    private(set) var notes: [AppleNote] = []
    private(set) var open: OpenAppleNote?
    private(set) var loading = false
    private(set) var saving = Saving.clean
    private(set) var problem: String?
    private(set) var denied = false
    /// The user asked for Apple's notes at least once, and macOS let the island.
    private(set) var connected: Bool {
        didSet { defaults.set(connected, forKey: Self.connectedKey) }
    }
    var search = ""

    @ObservationIgnored private let bridge: AppleNotesBridge
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let backups: URL
    @ObservationIgnored private var pause: Task<Void, Never>?
    @ObservationIgnored private var writing: Task<Void, Never>?
    private static let connectedKey = "notes.apple.connected"

    init(
        bridge: AppleNotesBridge = .live, defaults: UserDefaults = .standard,
        backups: URL = AppSupport.file("Backups").appending(path: "notes")
    ) {
        self.bridge = bridge
        self.defaults = defaults
        self.backups = backups
        connected = defaults.bool(forKey: Self.connectedKey)
    }

    /// Newest first, narrowed to the search by name or folder.
    var visible: [AppleNote] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return notes.filter {
            query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
                || $0.folder.localizedCaseInsensitiveContains(query)
        }
        .sorted { $0.modified > $1.modified }
    }

    private struct Reading: Decodable {
        var locked: Bool
        var body: String?
        var text: String?
        var attachments: [AppleAttachment]?
        var modified: Double?
    }

    private struct Written: Decodable {
        var id: String?
        var conflict: Bool?
        var modified: Double?
    }

    private func ask<T: Decodable>(_ type: T.Type, _ script: String, _ arguments: [String] = []) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await bridge.run(script, arguments))
    }

    private func explain(_ error: any Error) {
        switch error as? AppleNotesBridge.Failure {
        case .notAllowed:
            denied = true
            problem = nil
        case .missing: problem = "Cette note n'existe plus dans Notes."
        default:
            problem = "Notes n'a pas répondu."
            Log.features.error("Notes: \(String(describing: error), privacy: .private)")
        }
    }

    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            notes = try await ask([AppleNote].self, AppleNotesBridge.list)
            connected = true
            denied = false
            problem = nil
            // The open note, unchanged here, follows what changed elsewhere.
            if let open, let id = open.id, open.draft == open.saved, let listed = notes.first(where: { $0.id == id }),
                abs(listed.modified - open.modified) > 0.5
            {
                await reload()
            }
        } catch {
            explain(error)
        }
    }

    func choose(_ note: AppleNote) async {
        await flush()
        // A change that couldn't be written keeps its note on screen.
        guard open.map({ $0.draft == $0.saved }) ?? true else { return }
        await read(note.id, locked: note.locked)
    }

    /// Takes Notes' version of the open note, dropping what's typed here.
    func reload() async {
        guard let id = open?.id else { return }
        await read(id, locked: false)
    }

    private func read(_ id: String, locked: Bool) async {
        saving = .clean
        problem = nil
        if locked {
            open = OpenAppleNote(
                id: id, draft: "", saved: "", readOnlyReason: "Note verrouillée : ouvre-la dans Notes.")
            return
        }
        do {
            let reading = try await ask(Reading.self, AppleNotesBridge.read, [id])
            guard !reading.locked else { return await read(id, locked: true) }
            let carried = reading.attachments ?? []
            let format = carried.isEmpty ? AppleNoteText(html: reading.body ?? "") : nil
            let text = format?.text ?? reading.text ?? ""
            open = OpenAppleNote(
                id: id, draft: text, format: format, saved: text, modified: reading.modified ?? 0,
                original: reading.body,
                readOnlyReason: format != nil ? nil : Self.reason(for: reading.body ?? ""),
                body: reading.body ?? "", attachments: carried)
        } catch {
            explain(error)
        }
    }

    /// Why a richer note stays as it is here, with what the page can't tell: Apple's scripts give a
    /// checklist as plain bullets, without its ticks.
    static func reason(for body: String) -> String {
        body.contains("<ul")
            ? "Pour la modifier, ouvre-la dans Notes. Les cases à cocher apparaissent ici comme des puces : Apple ne donne pas leur état."
            : "Pour la modifier, ouvre-la dans Notes : la réécrire d'ici pourrait l'abîmer."
    }

    func newNote() async {
        await flush()
        guard open.map({ $0.draft == $0.saved }) ?? true else { return }
        saving = .clean
        open = OpenAppleNote(id: nil, draft: "", format: AppleNoteText(html: ""), saved: "")
    }

    /// Typing: written to Notes once it pauses.
    func type(_ text: String) {
        guard var note = open, note.format != nil, note.draft != text else { return }
        note.draft = text
        open = note
        guard saving != .conflict else { return }
        saving = .pending
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    /// Writes what's typed now. Writes never overlap: each waits for the one before.
    func flush() async {
        pause?.cancel()
        let before = writing
        let task = Task { [weak self] in
            await before?.value
            await self?.write()
        }
        writing = task
        await task.value
    }

    private func write() async {
        guard let note = open, let format = note.format, note.draft != note.saved, saving != .conflict else { return }
        let text = note.draft
        // An empty new note isn't worth a note; an emptied old one is left for Notes to delete.
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        saving = .saving
        do {
            let written: Written
            if let id = note.id {
                if let original = note.original { try backUp(original, of: id) }
                written = try await ask(
                    Written.self, AppleNotesBridge.write, [id, format.html(for: text), String(note.modified)])
            } else {
                written = try await ask(Written.self, AppleNotesBridge.create, [AppleNoteText.html(forNew: text)])
            }
            if written.conflict == true {
                saving = .conflict
                return
            }
            // The user may have typed on, or the island moved to another note, while Notes worked.
            if var now = open, now.id == note.id {
                now.id = note.id ?? written.id
                now.saved = text
                now.modified = written.modified ?? now.modified
                now.original = nil
                open = now
                saving = now.draft == text ? .saved : .pending
            }
            problem = nil
            let id = note.id ?? written.id ?? ""
            let title = String(text.prefix { $0 != "\n" })
            let folder = notes.first { $0.id == id }?.folder ?? "Notes"
            notes.removeAll { $0.id == id }
            notes.append(
                AppleNote(
                    id: id, name: title, folder: folder, modified: written.modified ?? Date.now.timeIntervalSince1970,
                    locked: false))
        } catch {
            saving = .pending
            explain(error)
        }
    }

    /// The note as it was before the island first changed it, kept on this Mac.
    private func backUp(_ html: String, of id: String) throws {
        let name = SHA256.hash(data: Data(id.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try Data(html.utf8).write(
            to: backups.appending(path: "\(name)-\(Int(Date.now.timeIntervalSince1970)).html"), options: .atomic)
    }

    /// After a conflict: what's typed here becomes a note of its own, and nothing is lost.
    func keepAsNewNote() async {
        guard var note = open else { return }
        note.id = nil
        note.saved = ""
        note.original = nil
        note.format = AppleNoteText(html: "")
        open = note
        saving = .pending
        await flush()
    }

    func showInNotes() async {
        await flush()
        guard let id = open?.id else { return }
        do { _ = try await bridge.run(AppleNotesBridge.show, [id]) } catch { explain(error) }
    }
}
