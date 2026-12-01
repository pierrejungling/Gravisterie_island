// SPDX-License-Identifier: MIT
import AppKit
import Foundation

/// One app with something to play, as the system lists them.
public struct MediaSession: Decodable, Identifiable, Hashable, Sendable {
    /// The playing process, which for a browser is a helper of `app`.
    public var id: String
    /// The app's bundle identifier.
    public var app: String
    public var name: String
    public var title: String
    public var artist: String
    public var playing: Bool
    /// The one the system's media keys, and the adapter's commands, work.
    public var active: Bool
    /// A small PNG, empty without a cover.
    public var artwork: String
    public var duration: Double?
    public var elapsed: Double?
    /// When `elapsed` was read, in seconds since 1970.
    public var timestamp: Double?
    public var rate: Double?

    /// The session as the player draws it.
    var nowPlaying: NowPlaying {
        NowPlaying(
            title: title, artist: artist.isEmpty ? name : artist, isPlaying: playing,
            playbackRate: rate.flatMap { $0 > 0 ? $0 : nil } ?? 1, duration: duration.flatMap { $0 > 0 ? $0 : nil },
            elapsed: elapsed, timestamp: timestamp.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil },
            artwork: Data(base64Encoded: artwork), appBundleID: app,
            skipsByInterval: ScriptedPlayer(bundleID: app) == nil)
    }

    var cover: NSImage? { Data(base64Encoded: artwork).flatMap(NSImage.init(data:)) }

    var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) }

    /// What can be done with it from here. macOS routes commands to the active session only; Music and
    /// Spotify can also be scripted. Anything else is worked in its own app.
    enum Control: Equatable {
        case system, script(ScriptedPlayer), browser(BrowserPlayer), openOnly
    }

    var control: Control {
        // A browser is worked in its own tab even when it's the system's player: macOS may send the
        // command to another app, and the tab is exact.
        if let browser = BrowserPlayer(rawValue: app) { return .browser(browser) }
        if active { return .system }
        if let player = ScriptedPlayer(bundleID: app) { return .script(player) }
        return .openOnly
    }

    static func marking(_ sessions: [MediaSession], active: NowPlaying?) -> [MediaSession] {
        sessions.map { session in
            var session = session
            session.active = session.app == active?.appBundleID && session.title == active?.title
            // For the system's player its own report is the fresher word on whether it plays.
            if session.active, let active { session.playing = active.isPlaying }
            return session
        }
        .sorted(by: order)
    }

    /// What stands in for a missing system player: something playing, Music first; else what was
    /// already shown, now paused.
    static func standIn(in sessions: [MediaSession], showing title: String?) -> MediaSession? {
        sessions.filter(\.playing).min(by: chipOrder) ?? sessions.first { $0.title == title }
    }

    /// The one the player is on: the user's pick while it's still there; else what is playing,
    /// Music first when several are; with everything paused, what was heard last, so pausing never
    /// swaps the player to something else; else Music.
    static func chosen(in sessions: [MediaSession], picked: String?, heard: Heard? = nil) -> MediaSession? {
        sessions.first { $0.id == picked }
            ?? leading(sessions)
            ?? sessions.first { $0.id == heard?.id }
            ?? sessions.filter { $0.app == heard?.app }.min(by: chipOrder)
            ?? sessions.first(where: \.isMusic)
    }

    /// The playing one that comes first, Music before the others.
    static func leading(_ sessions: [MediaSession]) -> MediaSession? {
        sessions.filter(\.playing).min(by: chipOrder)
    }

    /// What was playing last: its session when the list said so, else only its app.
    struct Heard: Equatable {
        var id: String?
        var app: String?
    }

    var isMusic: Bool { app == ScriptedPlayer.music.rawValue }

    /// The chips' order: Music first, then by name, so they don't move as things play and pause.
    static func chipOrder(_ lhs: MediaSession, _ rhs: MediaSession) -> Bool {
        if lhs.isMusic != rhs.isMusic { return lhs.isMusic }
        return (lhs.name, lhs.id) < (rhs.name, rhs.id)
    }

    /// Playing first, then the active one, then by name: a steady order while nothing changes.
    static func order(_ lhs: MediaSession, _ rhs: MediaSession) -> Bool {
        if lhs.playing != rhs.playing { return lhs.playing }
        if lhs.active != rhs.active { return lhs.active }
        return (lhs.name, lhs.id) < (rhs.name, rhs.id)
    }
}

/// One app's sound, as the Sound tab keeps it: Media works the very same mute and volume, so a
/// change in one shows in the other. Apps are named by bundle identifier.
public struct AppSoundControl {
    public var isMuted: @MainActor (String) -> Bool
    public var level: @MainActor (String) -> Double
    public var toggleMute: @MainActor (String) -> Void
    public var setLevel: @MainActor (Double, String) -> Void
    /// Muting or turning down needs macOS's permission to record system audio, and it's missing.
    public var needsPermission: @MainActor () -> Bool

    public init(
        isMuted: @escaping @MainActor (String) -> Bool, level: @escaping @MainActor (String) -> Double,
        toggleMute: @escaping @MainActor (String) -> Void, setLevel: @escaping @MainActor (Double, String) -> Void,
        needsPermission: @escaping @MainActor () -> Bool
    ) {
        self.isMuted = isMuted
        self.level = level
        self.toggleMute = toggleMute
        self.setLevel = setLevel
        self.needsPermission = needsPermission
    }
}

/// Runs the bundled NowPlayingSessions helper once. It only reads.
struct SessionsHelper: Sendable {
    let script: URL
    let framework: URL

    static func bundled(in bundle: Bundle) -> SessionsHelper? {
        guard let script = bundle.url(forResource: "now-playing-sessions", withExtension: "pl"),
            let framework = bundle.privateFrameworksURL?.appending(path: "NowPlayingSessions.framework"),
            FileManager.default.fileExists(atPath: framework.path)
        else { return nil }
        return SessionsHelper(script: script, framework: framework)
    }

    func read() async -> [MediaSession]? {
        await Task.detached(priority: .userInitiated) { () -> [MediaSession]? in
            let process = Process()
            process.executableURL = URL(filePath: MediaAdapter.perl)
            process.arguments = [script.path, framework.path]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
            // A helper that hangs is stopped; every question inside it gives up after a second.
            let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: watchdog)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            watchdog.cancel()
            return Self.parse(data)
        }.value
    }

    static func parse(_ data: Data) -> [MediaSession]? {
        (try? JSONDecoder().decode([MediaSession].self, from: data))?.sorted(by: MediaSession.order)
    }
}
