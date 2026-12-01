// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import Observation
import QuickLookUI
import SwiftUI

/// A file on the shelf, kept as a bookmark so it follows renames and moves.
public struct ShelfItem: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var bookmark: Data
    public var name: String
}

/// Files dropped on the notch, saved across launches. A file that disappears stays on the shelf,
/// marked missing, until the user removes it: nothing is dropped silently.
@MainActor
@Observable
public final class ShelfFeature: NotchFeature {
    public let id = FeatureID.shelf
    public var phase: FeaturePhase = .stopped {
        // Off screen, the pick is dropped, so the shelf never opens holding the keyboard for one.
        didSet { if phase == .foreground { refresh() } else { selection = [] } }
    }
    public private(set) var items: [ShelfItem] = []
    /// Where each file is now. An item without a location is missing.
    public private(set) var locations: [ShelfItem.ID: URL] = [:]
    /// The files picked in the tray.
    public var selection: Set<ShelfItem.ID> = []
    /// Raised when files land on the shelf.
    @ObservationIgnored public var onActivity: ((Activity) -> Void)?
    /// Sends files to an Android phone, in the build that can (the GitHub build's Quick Share).
    @ObservationIgnored public var sendToAndroid: (([URL]) -> Void)?
    /// Receiving from Android, for the footer, in the build that can.
    @ObservationIgnored public var androidControl: AnyView?

    // ponytail: a fixed cap keeps the shelf and its bookmark checks bounded; make it a setting if asked.
    static let capacity = 100
    /// A sandboxed build (the App Store edition) may only reach a dropped file again through a
    /// security-scoped bookmark, and holds access to each file while it's on the shelf.
    static let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    @ObservationIgnored private let storeURL: URL
    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private let quickLook = QuickLookSource()
    /// Files whose security scope is open, in a sandboxed build.
    @ObservationIgnored private var accessing: [ShelfItem.ID: URL] = [:]

    public init(storeURL: URL = AppSupport.file("shelf.json"), pasteboard: NSPasteboard = .general) {
        self.storeURL = storeURL
        self.pasteboard = pasteboard
        if let data = try? Data(contentsOf: storeURL) {
            items = (try? JSONDecoder().decode([ShelfItem].self, from: data)) ?? []
        }
        refresh()
    }

    /// The links kept beside the files.
    @ObservationIgnored public private(set) lazy var links = LinkStore()
    /// The texts kept there too, such as VAT and bank account numbers.
    @ObservationIgnored public private(set) lazy var infos = InfoStore()
    /// The files kept for good, beside the tray's passing ones.
    @ObservationIgnored public private(set) lazy var library = FileStore()

    public var view: some View { ShelfTabs(shelf: self, links: links, infos: infos, library: library) }

    /// Adds dropped files, skipping ones already on the shelf. Returns whether anything was added.
    @discardableResult
    public func add(_ urls: [URL]) -> Bool {
        var known = Set(locations.values.map(\.standardizedFileURL))
        var added: [ShelfItem] = []
        for url in urls where url.isFileURL && !known.contains(url.standardizedFileURL) {
            guard let bookmark = try? url.bookmarkData(options: Self.bookmarkOptions) else { continue }
            let item = ShelfItem(bookmark: bookmark, name: url.lastPathComponent)
            added.append(item)
            locations[item.id] = url
            known.insert(url.standardizedFileURL)
        }
        guard !added.isEmpty else { return false }
        items = Array((items + added).suffix(Self.capacity))
        save()
        let title = added.count == 1 ? "1 file" : "\(added.count) files"
        onActivity?(Activity(feature: .shelf, symbol: "tray.and.arrow.down.fill", title: title, duration: .seconds(2)))
        return true
    }

    /// Takes files off the shelf; they stay on disk.
    public func remove(_ gone: [ShelfItem]) {
        let ids = Set(gone.map(\.id))
        items.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
        for id in ids {
            locations[id] = nil
            accessing.removeValue(forKey: id)?.stopAccessingSecurityScopedResource()
        }
        save()
    }

    public func removeAll() { remove(items) }

    /// A click picks just this file; with ⌘ it adds it to the pick, or takes it out.
    public func select(_ item: ShelfItem, adding: Bool) {
        selection = adding ? selection.symmetricDifference([item.id]) : [item.id]
    }

    /// The picked files, in shelf order.
    public var selected: [ShelfItem] { items.filter { selection.contains($0.id) } }

    /// What the tray's bar acts on: the picked files, or every file when none is picked.
    public var targets: [ShelfItem] { selection.isEmpty ? items : selected }

    /// The file's current location, or nil if it's missing.
    public func url(for item: ShelfItem) -> URL? { locations[item.id] }

    /// Previews the files, one after another with the panel's arrows.
    public func quickLook(_ items: [ShelfItem]) {
        let urls = items.compactMap(url(for:))
        guard !urls.isEmpty else { return }
        quickLook.show(urls)
    }

    /// Puts the files on the clipboard, as Finder's Copy does, to paste in Finder or an app.
    public func copy(_ items: [ShelfItem]) {
        let urls = items.compactMap(url(for:))
        guard !urls.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
    }

    /// Adds the files on the clipboard. Returns whether any were new to the shelf.
    @discardableResult
    public func paste() -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return add(pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? [])
    }

    public func airDrop(_ items: [ShelfItem]) {
        let urls = items.compactMap(url(for:))
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        NSApp.activate()
        service.perform(withItems: urls)
    }

    public func reveal(_ item: ShelfItem) {
        guard let url = url(for: item) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Finds every file again and renews bookmarks that went stale after a move or rename.
    func refresh() {
        var found: [ShelfItem.ID: URL] = [:]
        var renewed = false
        for index in items.indices {
            var stale = false
            let item = items[index]
            guard
                let url = try? URL(
                    resolvingBookmarkData: item.bookmark, options: Self.resolutionOptions, bookmarkDataIsStale: &stale)
            else { continue }
            if Self.sandboxed, accessing[item.id] == nil, url.startAccessingSecurityScopedResource() {
                accessing[item.id] = url
            }
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            found[item.id] = url
            if stale, let fresh = try? url.bookmarkData(options: Self.bookmarkOptions) {
                items[index].bookmark = fresh
                items[index].name = url.lastPathComponent
                renewed = true
            }
        }
        locations = found
        if renewed { save() }
    }

    private static var bookmarkOptions: URL.BookmarkCreationOptions { sandboxed ? .withSecurityScope : [] }
    private static var resolutionOptions: URL.BookmarkResolutionOptions { sandboxed ? .withSecurityScope : [] }

    private func save() {
        do {
            try JSONEncoder().encode(items).write(to: storeURL, options: .atomic)
        } catch {
            Log.features.error("Couldn't save the shelf: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Feeds files to the shared Quick Look panel, independent of the notch's views, so the preview
/// stays open when the notch collapses.
@MainActor
private final class QuickLookSource: NSObject, @preconcurrency QLPreviewPanelDataSource {
    private var urls: [URL] = []

    func show(_ urls: [URL]) {
        self.urls = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        urls.indices.contains(index) ? urls[index] as NSURL : nil
    }
}
