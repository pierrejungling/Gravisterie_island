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

/// Holds La Gravisterie's backgrounds on day or night for a while: the animated page that Plash and the
/// screen saver show, and the Mac's desktop picture. A choice lasts until the next sunrise or sunset,
/// then the sun decides again.
///
/// It talks to them through small files they read: the page reads `gv-mode.js` beside it, and the
/// desktop's hourly script reads `force.txt`. Each also forgets the choice by itself at the next
/// sunrise or sunset, so it ends on time even while this app isn't running.
@MainActor
@Observable
public final class LookOverrides {
    public enum Target: String, Sendable {
        case animated, wallpaper
    }

    public private(set) var animated = LookMode.auto
    public private(set) var wallpaper = LookMode.auto
    /// Where the animated page lives; its folder and the folders inside it get the choice.
    public private(set) var animatedFolder: URL?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let wallpaperFolder: URL
    @ObservationIgnored private let isDay: (Date) -> Bool
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let applyWallpaper: (URL) -> Void

    static let folderKey = "look.animatedFolder"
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
        animated = stored(.animated)?.mode ?? .auto
        wallpaper = stored(.wallpaper)?.mode ?? .auto
        refresh()
    }

    // MARK: What's there

    /// Whether the desktop picture is the one La Gravisterie's script sets.
    public var wallpaperAvailable: Bool {
        FileManager.default.fileExists(atPath: wallpaperFolder.appending(path: "appliquer.sh").path)
    }

    public var animatedAvailable: Bool {
        animatedFolder.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    public func mode(for target: Target) -> LookMode { target == .animated ? animated : wallpaper }

    // MARK: Choosing

    public func setAnimatedFolder(_ folder: URL?) {
        animatedFolder = folder
        defaults.set(folder?.path, forKey: Self.folderKey)
        if animated != .auto { writeAnimated(animated) }
    }

    public func choose(_ mode: LookMode, for target: Target) {
        switch target {
        case .animated: animated = mode
        case .wallpaper: wallpaper = mode
        }
        if mode == .auto {
            defaults.removeObject(forKey: Self.key(target))
        } else {
            defaults.set("\(mode.rawValue):\(isDay(now()) ? "jour" : "nuit")", forKey: Self.key(target))
        }
        switch target {
        case .animated: writeAnimated(mode)
        case .wallpaper: writeWallpaper(mode)
        }
    }

    /// Lets a choice go once the sun has risen or set since it was made.
    public func refresh() {
        for target in [Target.animated, .wallpaper] {
            guard let held = stored(target), held.base != (isDay(now()) ? "jour" : "nuit") else { continue }
            choose(.auto, for: target)
        }
    }

    // MARK: Files

    private func stored(_ target: Target) -> (mode: LookMode, base: String)? {
        guard let text = defaults.string(forKey: Self.key(target)) else { return nil }
        let parts = text.split(separator: ":").map(String.init)
        guard parts.count == 2, let mode = LookMode(rawValue: parts[0]), mode != .auto else { return nil }
        return (mode, parts[1])
    }

    /// The page and the folders inside it that hold a page of their own.
    private var animatedTargets: [URL] {
        guard let folder = animatedFolder else { return [] }
        let manager = FileManager.default
        let inside = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        let pages = inside.filter { url in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return false }
            return ((try? manager.contentsOfDirectory(atPath: url.path)) ?? []).contains { $0.hasSuffix(".html") }
        }
        return [folder] + pages
    }

    private func writeAnimated(_ mode: LookMode) {
        let text =
            mode == .auto
            ? "window.GV_FORCE=null;\n"
            : "window.GV_FORCE={id:\"\(Int(now().timeIntervalSince1970))\",mode:\"\(mode.rawValue)\"};\n"
        for folder in animatedTargets {
            try? text.write(to: folder.appending(path: "gv-mode.js"), atomically: true, encoding: .utf8)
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
