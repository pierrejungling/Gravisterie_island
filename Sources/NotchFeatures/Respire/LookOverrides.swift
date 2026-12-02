// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import Observation
import SwiftUI

/// How a background is shown: by the sun as it always was, or held on day or night.
public enum LookMode: String, CaseIterable, Identifiable, Sendable {
    case auto, jour, nuit

    public var id: Self { self }

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .jour: "Jour"
        case .nuit: "Nuit"
        }
    }
}

/// Holds La Gravisterie's backgrounds on day or night for a while: the animated page that Plash shows, the
/// copy of it that the screen saver shows, and the Mac's desktop picture. A choice lasts until the next
/// sunrise or sunset, then the sun decides again.
///
/// It talks to them through what they read: each page reads `gv-mode.js` beside it, once a second, and
/// carries the choice inside itself too, for a screen saver that can't read a neighbor; the desktop's
/// script reads `force.txt`. Each also forgets the choice by itself at the next sunrise or sunset, so it
/// ends on time even while this app isn't running.
@MainActor
@Observable
public final class LookOverrides {
    public enum Target: String, CaseIterable, Sendable {
        case animated, saver, wallpaper
    }

    public private(set) var animated = LookMode.auto
    public private(set) var saver = LookMode.auto
    public private(set) var wallpaper = LookMode.auto
    /// Where the animated page lives; its folder and the folders inside it get the choice.
    public private(set) var animatedFolder: URL?
    /// Where the screen saver's copy of the page lives.
    public private(set) var saverFolder: URL?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let wallpaperFolder: URL
    @ObservationIgnored private let isDay: (Date) -> Bool
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let applyWallpaper: (URL) -> Void

    static let folderKey = "look.animatedFolder"
    static let saverFolderKey = "look.saverFolder"
    /// Where a screen saver's page is usually put, since it can't read most folders.
    static let sharedFolder = URL(filePath: "/Users/Shared/FondGravisterie", directoryHint: .isDirectory)
    private static func key(_ target: Target) -> String { "look.\(target.rawValue)" }

    public convenience init() {
        self.init(
            defaults: .standard,
            wallpaperFolder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appending(path: "FondEcranGravisterie", directoryHint: .isDirectory),
            isDay: { DayNight.isDay(at: $0) }, now: { .now },
            applyWallpaper: { folder in
                let script = folder.appending(path: "appliquer.sh")
                guard FileManager.default.fileExists(atPath: script.path) else { return }
                let process = Process()
                process.executableURL = URL(filePath: "/bin/bash")
                process.arguments = [script.path]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try? process.run()
            })
    }

    init(
        defaults: UserDefaults, wallpaperFolder: URL, isDay: @escaping (Date) -> Bool, now: @escaping () -> Date,
        applyWallpaper: @escaping (URL) -> Void
    ) {
        self.defaults = defaults
        self.wallpaperFolder = wallpaperFolder
        self.isDay = isDay
        self.now = now
        self.applyWallpaper = applyWallpaper
        animatedFolder = defaults.string(forKey: Self.folderKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
        saverFolder =
            defaults.string(forKey: Self.saverFolderKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? (FileManager.default.fileExists(atPath: Self.sharedFolder.path) ? Self.sharedFolder : nil)
        for target in Target.allCases { set(stored(target)?.mode ?? .auto, for: target) }
        refresh()
    }

    // MARK: What's there

    /// Whether the desktop picture is the one La Gravisterie's script sets.
    public var wallpaperAvailable: Bool {
        FileManager.default.fileExists(atPath: wallpaperFolder.appending(path: "appliquer.sh").path)
    }

    public func available(_ target: Target) -> Bool {
        switch target {
        case .wallpaper: wallpaperAvailable
        case .animated: animatedFolder.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        case .saver: saverFolder.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }
    }

    public func folder(for target: Target) -> URL? {
        switch target {
        case .animated: animatedFolder
        case .saver: saverFolder
        case .wallpaper: nil
        }
    }

    public func mode(for target: Target) -> LookMode {
        switch target {
        case .animated: animated
        case .saver: saver
        case .wallpaper: wallpaper
        }
    }

    /// When a held choice ends: the next sunrise or sunset. Nil while the sun decides.
    public func until(_ target: Target) -> Date? {
        mode(for: target) == .auto ? nil : DayNight.next(after: now()).time
    }

    private func set(_ mode: LookMode, for target: Target) {
        switch target {
        case .animated: animated = mode
        case .saver: saver = mode
        case .wallpaper: wallpaper = mode
        }
    }

    // MARK: Choosing

    public func setFolder(_ folder: URL?, for target: Target) {
        switch target {
        case .animated:
            animatedFolder = folder
            defaults.set(folder?.path, forKey: Self.folderKey)
        case .saver:
            saverFolder = folder
            defaults.set(folder?.path, forKey: Self.saverFolderKey)
        case .wallpaper: return
        }
        if mode(for: target) != .auto { write(mode(for: target), for: target) }
    }

    public func choose(_ mode: LookMode, for target: Target) {
        set(mode, for: target)
        if mode == .auto {
            defaults.removeObject(forKey: Self.key(target))
        } else {
            // The choice, what the sun said when it was made, and when it ends: Lilt reads the same text.
            let ends = Int(DayNight.next(after: now()).time.timeIntervalSince1970)
            defaults.set("\(mode.rawValue):\(isDay(now()) ? "jour" : "nuit"):\(ends)", forKey: Self.key(target))
        }
        write(mode, for: target)
    }

    /// Lets a choice go once the sun has risen or set since it was made.
    public func refresh() {
        for target in Target.allCases {
            guard let held = stored(target), held.base != (isDay(now()) ? "jour" : "nuit") else { continue }
            choose(.auto, for: target)
        }
    }

    // MARK: Files

    private func stored(_ target: Target) -> (mode: LookMode, base: String)? {
        guard let text = defaults.string(forKey: Self.key(target)) else { return nil }
        let parts = text.split(separator: ":").map(String.init)
        guard parts.count >= 2, let mode = LookMode(rawValue: parts[0]), mode != .auto else { return nil }
        return (mode, parts[1])
    }

    private func write(_ mode: LookMode, for target: Target) {
        switch target {
        case .wallpaper: writeWallpaper(mode)
        case .animated, .saver: writePage(mode, in: folder(for: target))
        }
    }

    /// The folder and the folders inside it that hold a page of their own.
    private func pageFolders(_ folder: URL?) -> [URL] {
        guard let folder else { return [] }
        let manager = FileManager.default
        let inside = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        let pages = inside.filter { url in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return false }
            return ((try? manager.contentsOfDirectory(atPath: url.path)) ?? []).contains { $0.hasSuffix(".html") }
        }
        return [folder] + pages
    }

    /// The choice as the page reads it: in `gv-mode.js` beside it, which a page already open picks up
    /// within a second, and inside the page, where a screen saver starting up finds it with no neighbor.
    private func writePage(_ mode: LookMode, in folder: URL?) {
        let value =
            mode == .auto ? "null" : "{id:\"\(Int(now().timeIntervalSince1970))\",mode:\"\(mode.rawValue)\"}"
        for directory in pageFolders(folder) {
            try? "window.GV_FORCE=\(value);\n".write(
                to: directory.appending(path: "gv-mode.js"), atomically: true, encoding: .utf8)
            let pages = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter {
                $0.hasSuffix(".html")
            }
            for name in pages {
                let file = directory.appending(path: name)
                guard var text = try? String(contentsOf: file, encoding: .utf8),
                    let range = text.range(of: #"window\.GV_FORCE=[^;]*;/\*GVFORCE\*/"#, options: .regularExpression)
                else { continue }
                text.replaceSubrange(range, with: "window.GV_FORCE=\(value);/*GVFORCE*/")
                try? text.write(to: file, atomically: true, encoding: .utf8)
            }
        }
    }

    private func writeWallpaper(_ mode: LookMode) {
        let file = wallpaperFolder.appending(path: "force.txt")
        if mode == .auto {
            try? FileManager.default.removeItem(at: file)
        } else {
            try? mode.rawValue.write(to: file, atomically: true, encoding: .utf8)
        }
        applyWallpaper(wallpaperFolder)
    }
}
