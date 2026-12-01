// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import Observation

/// A link kept on the shelf, to copy again and again.
public struct ShelfLink: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var title: String
    public var url: String
    /// What it's filed under, such as a brand; empty for none.
    public var group: String
}

/// The links, kept on this Mac only, in the order they were added within each group.
@MainActor
@Observable
public final class LinkStore {
    public private(set) var links: [ShelfLink] = []
    @ObservationIgnored private let storeURL: URL
    @ObservationIgnored private let pasteboard: NSPasteboard
    /// A file that couldn't be read is never written over.
    @ObservationIgnored private var unreadable = false

    public init(storeURL: URL = AppSupport.file("links.json"), pasteboard: NSPasteboard = .general) {
        self.storeURL = storeURL
        self.pasteboard = pasteboard
        guard let data = try? Data(contentsOf: storeURL) else { return }
        do {
            links = try JSONDecoder().decode([ShelfLink].self, from: data)
        } catch {
            unreadable = true
            Log.features.error("Couldn't read the links: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A web address as typed: "gravisterie.be" gains https. Nil for anything that isn't one.
    nonisolated public static func address(_ text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if !text.contains("://") {
            guard !text.contains(":") else { return nil }  // mailto:, javascript: and the like
            text = "https://" + text
        }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            let host = url.host(), host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".")
        else { return nil }
        return text
    }

    /// A name for a link that wasn't given one: its site.
    nonisolated static func suggestedTitle(_ address: String) -> String {
        let host = URL(string: address)?.host() ?? address
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The groups in the order they first appear, the unfiled links first.
    public var groups: [String] {
        var seen: [String] = []
        for link in links where !seen.contains(link.group) { seen.append(link.group) }
        return seen.sorted { ($0.isEmpty ? 0 : 1) < ($1.isEmpty ? 0 : 1) }
    }

    public func links(in group: String) -> [ShelfLink] { links.filter { $0.group == group } }

    /// Adds a link, or saves the one with `id`. False when the address isn't a web address.
    @discardableResult
    public func save(title: String, url: String, group: String, id: ShelfLink.ID? = nil) -> Bool {
        guard let address = Self.address(url) else { return false }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = ShelfLink(
            id: id ?? UUID(), title: name.isEmpty ? Self.suggestedTitle(address) : name, url: address,
            group: group.trimmingCharacters(in: .whitespacesAndNewlines))
        if let index = links.firstIndex(where: { $0.id == link.id }) {
            links[index] = link
        } else {
            links.append(link)
        }
        write()
        return true
    }

    public func remove(_ link: ShelfLink) {
        links.removeAll { $0.id == link.id }
        write()
    }

    /// Moves a link one place within its group.
    public func move(_ link: ShelfLink, by step: Int) {
        let group = links(in: link.group)
        guard let place = group.firstIndex(of: link), group.indices.contains(place + step),
            let from = links.firstIndex(of: link), let to = links.firstIndex(of: group[place + step])
        else { return }
        links.swapAt(from, to)
        write()
    }

    public func copy(_ link: ShelfLink) { put(link.url) }

    /// Every address of a group, one per line, to paste into a post.
    public func copy(group: String) { put(links(in: group).map(\.url).joined(separator: "\n")) }

    private func put(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func write() {
        guard !unreadable else { return }
        do {
            try JSONEncoder().encode(links).write(to: storeURL, options: .atomic)
        } catch {
            Log.features.error("Couldn't save the links: \(error.localizedDescription, privacy: .public)")
        }
    }
}
