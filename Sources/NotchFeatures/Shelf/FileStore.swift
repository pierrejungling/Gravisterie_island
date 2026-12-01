// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import Observation

/// A file kept on the shelf for good, such as a logo, with its versions (PNG, SVG, PDF…).
public struct ShelfFile: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var title: String
    /// What it's filed under, such as a brand; empty for none.
    public var group: String
    /// The names of its files, in the library's folder for it.
    public var versions: [String]
    /// The version a click copies and a drag carries; the first when nil.
    public var chosen: String?
}

/// The library: its own copies of the files, kept on this Mac, so they stay reachable when the
/// originals move or iCloud evicts them. Removing one sends the copy to the Trash.
@MainActor
@Observable
public final class FileStore {
    /// A file being added or edited, kept here so it survives the notch closing while the user
    /// picks files in another window.
    struct Draft: Equatable {
        var id: ShelfFile.ID?
        var title = ""
        var group = ""
        var added: [URL] = []
    }

    public private(set) var files: [ShelfFile] = []
    var draft: Draft?
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let pasteboard: NSPasteboard
    /// An index that couldn't be read is never written over.
    @ObservationIgnored private var unreadable = false
    private var index: URL { folder.appending(path: "index.json") }

    public init(folder: URL = AppSupport.file("Fichiers"), pasteboard: NSPasteboard = .general) {
        self.folder = folder
        self.pasteboard = pasteboard
        guard let data = try? Data(contentsOf: folder.appending(path: "index.json")) else { return }
        do {
            files = try JSONDecoder().decode([ShelfFile].self, from: data)
        } catch {
            unreadable = true
            Log.features.error("Couldn't read the files: \(error.localizedDescription, privacy: .public)")
        }
    }

    public var groups: [String] {
        var seen: [String] = []
        for file in files where !seen.contains(file.group) { seen.append(file.group) }
        return seen.sorted { ($0.isEmpty ? 0 : 1) < ($1.isEmpty ? 0 : 1) }
    }

    public func files(in group: String) -> [ShelfFile] { files.filter { $0.group == group } }

    public func url(_ version: String, of file: ShelfFile) -> URL {
        folder.appending(path: file.id.uuidString).appending(path: version)
    }

    public func current(_ file: ShelfFile) -> String {
        file.chosen.flatMap { file.versions.contains($0) ? $0 : nil } ?? file.versions.first ?? ""
    }

    /// "PNG", or "PNG · blanc" when two versions share a format.
    public static func label(_ version: String, among versions: [String]) -> String {
        let name = URL(filePath: version)
        let format = name.pathExtension.uppercased()
        guard versions.filter({ URL(filePath: $0).pathExtension.uppercased() == format }).count > 1 else { return format }
        return "\(format) · \(name.deletingPathExtension().lastPathComponent)"
    }

    /// PNG first, as the one most apps take.
    static func ordered(_ versions: [String]) -> [String] {
        let order = ["png", "svg", "pdf", "jpg", "jpeg"]
        func rank(_ name: String) -> Int {
            order.firstIndex(of: URL(filePath: name).pathExtension.lowercased()) ?? order.count
        }
        return versions.sorted { (rank($0), $0) < (rank($1), $1) }
    }

    /// Adds a file, or saves the one with `id`, copying `adding` into the library and dropping
    /// `removing`. False when it would be left with no version.
    @discardableResult
    public func save(
        title: String, group: String, adding: [URL] = [], removing: Set<String> = [], id: ShelfFile.ID? = nil
    ) -> Bool {
        let old = files.first { $0.id == id }
        var file = old ?? ShelfFile(title: "", group: "", versions: [])
        let home = folder.appending(path: file.id.uuidString)
        var versions = file.versions.filter { !removing.contains($0) }
        for source in adding where source.isFileURL {
            var name = source.lastPathComponent
            var copy = 2
            while file.versions.contains(name) || versions.contains(name) {
                name = "\(source.deletingPathExtension().lastPathComponent) \(copy).\(source.pathExtension)"
                copy += 1
            }
            do {
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: source, to: home.appending(path: name))
                versions.append(name)
            } catch {
                Log.features.error("Couldn't keep a file: \(error.localizedDescription, privacy: .public)")
            }
        }
        guard !versions.isEmpty else { return false }
        for name in removing where file.versions.contains(name) {
            try? FileManager.default.trashItem(at: home.appending(path: name), resultingItemURL: nil)
        }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        file.title =
            name.isEmpty ? URL(filePath: versions[0]).deletingPathExtension().lastPathComponent : name
        file.group = group.trimmingCharacters(in: .whitespacesAndNewlines)
        file.versions = Self.ordered(versions)
        if let place = files.firstIndex(where: { $0.id == file.id }) {
            files[place] = file
        } else {
            files.append(file)
        }
        write()
        return true
    }

    public func choose(_ version: String, for file: ShelfFile) {
        guard let place = files.firstIndex(where: { $0.id == file.id }) else { return }
        files[place].chosen = version
        write()
    }

    public func remove(_ file: ShelfFile) {
        guard !unreadable else { return }
        files.removeAll { $0.id == file.id }
        try? FileManager.default.trashItem(at: folder.appending(path: file.id.uuidString), resultingItemURL: nil)
        write()
    }

    public func move(_ file: ShelfFile, by step: Int) {
        let group = files(in: file.group)
        guard let place = group.firstIndex(of: file), group.indices.contains(place + step),
            let from = files.firstIndex(of: file), let to = files.firstIndex(of: group[place + step])
        else { return }
        files.swapAt(from, to)
        write()
    }

    /// Puts a version on the clipboard as a file, which Finder and mail paste; a PNG goes as a
    /// picture too, for apps that paste pictures.
    public func copy(_ file: ShelfFile, version: String? = nil) {
        let url = url(version ?? current(file), of: file)
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        if url.pathExtension.lowercased() == "png", let data = try? Data(contentsOf: url) {
            item.setData(data, forType: .png)
        }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    private func write() {
        guard !unreadable else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(files).write(to: index, options: .atomic)
        } catch {
            Log.features.error("Couldn't save the files: \(error.localizedDescription, privacy: .public)")
        }
    }
}
