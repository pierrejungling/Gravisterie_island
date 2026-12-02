// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import NotchTheme
import SwiftUI
import Testing

@testable import NotchFeatures

/// The Downloads folder read from a folder of its own, never the user's.
@MainActor
struct DownloadsTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "downloads-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func readsEachBrowsersFileInProgress() throws {
        let root = try folder()
        let safari = root.appending(path: "Atlas.pdf.download")
        try FileManager.default.createDirectory(at: safari, withIntermediateDirectories: true)
        let info: [String: Any] = ["DownloadEntryProgressBytesSoFar": 300, "DownloadEntryProgressTotalToLoad": 1200]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: safari.appending(path: "Info.plist"))
        let parsed = try #require(DownloadsFeature.partial(safari))
        #expect(parsed.name == "Atlas.pdf" && parsed.received == 300 && parsed.total == 1200)
        let chrome = root.appending(path: "Film.mov.crdownload")
        try Data(count: 512).write(to: chrome)
        let other = try #require(DownloadsFeature.partial(chrome))
        #expect(other.name == "Film.mov" && other.received == 512 && other.total == nil)
        #expect(DownloadsFeature.partial(root.appending(path: "Done.zip")) == nil)
    }

    @Test func allTheDownloadsAreOneActivity() throws {
        #expect(DownloadsFeature.activity(for: []) == nil)
        let one = DownloadsFeature.Download(path: "/a", name: "Blender-4.5.dmg", received: 25, total: 100, rate: 10 * 1024 * 1024)
        let single = try #require(DownloadsFeature.activity(for: [one]))
        #expect(single.feature == .downloads && single.title == "25 %" && single.level == 0.25)
        #expect(single.caption == "Blender-4.5.dmg" && single.detail?.contains("/s") == true)
        let unknown = DownloadsFeature.Download(path: "/b", name: "b", received: 2_000_000, total: nil)
        let both = try #require(DownloadsFeature.activity(for: [one, unknown]))
        #expect(both.caption == "2 fichiers" && both.level == 0 && both.title == "0 %", "an unknown size leaves the share unknown")
        #expect(DownloadsFeature.shortened("Un-très-long-nom-de-fichier-v2.3.1.dmg").count == 22)
    }

    @Test func tellsWhenAFileArrives() throws {
        let root = try folder()
        let downloads = DownloadsFeature(folder: root)
        var told: [Activity] = []
        var ongoing: [Activity?] = []
        downloads.onActivity = { told.append($0) }
        downloads.onOngoing = { ongoing.append($0) }
        try Data(count: 10).write(to: root.appending(path: "Ancien.txt"))
        downloads.scan(announcing: false)
        #expect(told.isEmpty && downloads.recent.count == 1)
        try Data(count: 10).write(to: root.appending(path: "Photo.jpg.part"))
        downloads.scan(announcing: true)
        #expect(downloads.downloads.map(\.name) == ["Photo.jpg"] && told.isEmpty)
        #expect(ongoing.last??.caption == "Photo.jpg")
        try FileManager.default.moveItem(at: root.appending(path: "Photo.jpg.part"), to: root.appending(path: "Photo.jpg"))
        downloads.scan(announcing: true)
        #expect(downloads.downloads.isEmpty && ongoing.last! == nil)
        #expect(told.map(\.caption) == ["Photo.jpg"] && told.first?.symbol == "checkmark")
        downloads.scan(announcing: true)
        #expect(told.count == 1, "told once")
    }

    /// With SNAPSHOT_DIR set: downloads, downloads-empty, each with -max, in `AUDIT_THEME`.
    @Test func drawsTheTab() throws {
        let theme = Themes.theme(ProcessInfo.processInfo.environment["AUDIT_THEME"] ?? "black")
        let downloads = DownloadsFeature(folder: try folder())
        let now = Date.now
        downloads.show(
            downloads: [
                .init(path: "/1", name: "Blender-4.5.1-macos-arm64.dmg", received: 412_000_000, total: 980_000_000, rate: 8_400_000),
                .init(path: "/2", name: "Rapport annuel.pdf", received: 1_200_000, total: nil, rate: 300_000),
            ],
            recent: [
                .init(url: URL(filePath: "/tmp/Facture-2026-11.pdf"), size: 182_000, added: now.addingTimeInterval(-120)),
                .init(url: URL(filePath: "/tmp/IMG_2041.HEIC"), size: 3_400_000, added: now.addingTimeInterval(-3600)),
                .init(url: URL(filePath: "/tmp/support-v2.stl"), size: 12_800_000, added: now.addingTimeInterval(-86400)),
            ])
        let empty = DownloadsFeature(folder: try folder())
        for (name, feature) in [("downloads", downloads), ("downloads-empty", empty)] {
            for (suffix, size) in [("", CGSize(width: 428, height: 220)), ("-max", CGSize(width: 688, height: 400))] {
                try render(feature.view, name: name + suffix, size: size, theme: theme)
            }
        }
    }

    private func render(_ view: some View, name: String, size: CGSize, theme: Theme) throws {
        let root = view.frame(width: size.width, height: size.height).padding(16)
            .background(theme.surface.color.color).foregroundStyle(.themeInk)
            .environment(\.colorScheme, theme.appearance.colorScheme).environment(\.theme, theme)
        let host = NSHostingView(rootView: root)
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: size.width + 32, height: size.height + 32),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: URL(filePath: directory).appending(path: "\(name).png"))
        }
    }
}

@MainActor
struct DownloadFractionTests {
    /// Safari's package with no Info.plist inside, only the attribute Finder reads, as macOS 27 writes it.
    @Test func theTotalFollowsFromTheShareTheBrowserNotes() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "fraction-\(UUID().uuidString)")
        let package = root.appending(path: "Icons.zip.download")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data(count: 1000).write(to: package.appending(path: "Icons.zip"))
        let value = Array("0,25".utf8)
        #expect(setxattr(package.path, "com.apple.progress.fractionCompleted", value, value.count, 0, 0) == 0)
        #expect(DownloadsFeature.fractionCompleted(package) == 0.25)
        let parsed = try #require(DownloadsFeature.partial(package))
        #expect(parsed.received == 1000 && parsed.total == 4000)
    }
}
