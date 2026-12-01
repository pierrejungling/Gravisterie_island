// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import Observation

/// A piece of text kept on the shelf to copy again and again, such as a VAT or bank account number.
public struct ShelfInfo: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var title: String
    public var value: String
    /// What it's filed under, such as a company; empty for none.
    public var group: String
}

/// The infos, kept on this Mac only, in the order they were added within each group.
@MainActor
@Observable
public final class InfoStore {
    public private(set) var infos: [ShelfInfo] = []
    @ObservationIgnored private let storeURL: URL
    @ObservationIgnored private let pasteboard: NSPasteboard
    /// A file that couldn't be read is never written over.
    @ObservationIgnored private var unreadable = false

    public init(storeURL: URL = AppSupport.file("infos.json"), pasteboard: NSPasteboard = .general) {
        self.storeURL = storeURL
        self.pasteboard = pasteboard
        guard let data = try? Data(contentsOf: storeURL) else { return }
        do {
            infos = try JSONDecoder().decode([ShelfInfo].self, from: data)
        } catch {
            unreadable = true
            Log.features.error("Couldn't read the infos: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The groups in the order they first appear, the unfiled infos first.
    public var groups: [String] {
        var seen: [String] = []
        for info in infos where !seen.contains(info.group) { seen.append(info.group) }
        return seen.sorted { ($0.isEmpty ? 0 : 1) < ($1.isEmpty ? 0 : 1) }
    }

    public func infos(in group: String) -> [ShelfInfo] { infos.filter { $0.group == group } }

    /// Adds an info, or saves the one with `id`. False without a value. One without a name goes by
    /// "Info".
    @discardableResult
    public func save(title: String, value: String, group: String, id: ShelfInfo.ID? = nil) -> Bool {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let info = ShelfInfo(
            id: id ?? UUID(), title: name.isEmpty ? "Info" : name, value: value,
            group: group.trimmingCharacters(in: .whitespacesAndNewlines))
        if let index = infos.firstIndex(where: { $0.id == info.id }) {
            infos[index] = info
        } else {
            infos.append(info)
        }
        write()
        return true
    }

    public func remove(_ info: ShelfInfo) {
        infos.removeAll { $0.id == info.id }
        write()
    }

    /// Moves an info one place within its group.
    public func move(_ info: ShelfInfo, by step: Int) {
        let group = infos(in: info.group)
        guard let place = group.firstIndex(of: info), group.indices.contains(place + step),
            let from = infos.firstIndex(of: info), let to = infos.firstIndex(of: group[place + step])
        else { return }
        infos.swapAt(from, to)
        write()
    }

    public func copy(_ info: ShelfInfo) { put(info.value) }

    /// A whole group, one "name: value" per line, to paste into a mail.
    public func copy(group: String) {
        put(infos(in: group).map { "\($0.title) : \($0.value)" }.joined(separator: "\n"))
    }

    private func put(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func write() {
        guard !unreadable else { return }
        do {
            try JSONEncoder().encode(infos).write(to: storeURL, options: .atomic)
        } catch {
            Log.features.error("Couldn't save the infos: \(error.localizedDescription, privacy: .public)")
        }
    }
}
