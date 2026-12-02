// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import NotchTheme
import Observation
import SwiftUI

/// A way to start the day's first music without opening Music: resume, one of the library's
/// playlists by name, or a link to an Apple Music playlist or station (a personal station can't be
/// reached by name, but its link plays it).
public struct QuickStart: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case resume, playlist, link }

    public var id = UUID()
    public var title: String
    public var kind: Kind
    /// The playlist's name, or the link; unused for resume.
    public var value = ""

    public static let resume = QuickStart(title: "Lire", kind: .resume)
}

/// The quick starts, kept between launches, and what starting one does.
@MainActor
@Observable
public final class QuickStarts {
    public private(set) var items: [QuickStart]
    /// A word on what's happening or what went wrong, shown under the buttons.
    public private(set) var note: String?
    /// The library's playlists, once asked for.
    public private(set) var playlists: [String] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var starting: Task<Void, Never>?
    private static let key = "media.quickStarts"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode([QuickStart].self, from: data) {
            items = saved
        } else {
            items = [.resume]
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: Self.key) }
    }

    public func add(_ item: QuickStart) {
        guard !items.contains(where: { $0.kind == item.kind && $0.value == item.value }) else { return }
        items.append(item)
        save()
    }

    public func remove(_ item: QuickStart) {
        guard item.kind != .resume else { return }
        items.removeAll { $0.id == item.id }
        save()
    }

    // MARK: Links

    /// A Music link as the app opens it: `music://` in place of `https://`. Nil for anything else.
    nonisolated static func musicURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: trimmed), let host = parts.host?.lowercased(),
            host == "music.apple.com" || host == "itunes.apple.com"
        else { return nil }
        parts.scheme = "music"
        return parts.url
    }

    /// A name for a link: "pierre-jungling-s-station" becomes "Pierre Jungling S Station".
    nonisolated static func title(forLink url: URL) -> String {
        let path = url.pathComponents.filter { $0 != "/" }
        let named = path.last { !$0.hasPrefix("ra.") && !$0.hasPrefix("pl.") && !$0.allSatisfy(\.isNumber) } ?? ""
        let words = named.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }
        if path.contains("station") { return words.isEmpty ? "Station" : words.joined(separator: " ") }
        return words.isEmpty ? "Apple Musique" : words.joined(separator: " ")
    }

    /// Adds the link on the clipboard, if it's one from Apple Music.
    @discardableResult
    public func addCopiedLink(from text: String? = NSPasteboard.general.string(forType: .string)) -> Bool {
        guard let text, let url = Self.musicURL(from: text) else {
            note = "Copie d'abord un lien Apple Musique (Partager › Copier le lien)."
            return false
        }
        add(QuickStart(title: Self.title(forLink: url), kind: .link, value: url.absoluteString))
        note = nil
        return true
    }

    // MARK: Starting

    /// A string safe inside an AppleScript quote.
    nonisolated static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    nonisolated static func script(for item: QuickStart) -> String? {
        switch item.kind {
        case .resume: "play"
        case .playlist: "play playlist \(quoted(item.value))"
        case .link: nil
        }
    }

    public func start(_ item: QuickStart) {
        starting?.cancel()
        note = "Lancement de « \(item.title) »…"
        starting = Task { [weak self] in
            guard let self else { return }
            guard await self.ensureMusic() else {
                self.note = "Je n'ai pas pu ouvrir Musique, ou macOS n'a pas autorisé son contrôle."
                return
            }
            if item.kind == .link {
                guard let url = Self.musicURL(from: item.value) else { return }
                NSWorkspace.shared.open(url)
                try? await Task.sleep(for: .seconds(1.5))
                self.note = nil
                return
            }
            let script = Self.script(for: item) ?? "play"
            if ScriptedPlayer.music.run(script) == nil {
                self.note = item.kind == .playlist ? "Musique n'a pas trouvé la playlist « \(item.value) »." : "Musique n'a pas répondu."
            } else {
                self.note = nil
            }
        }
    }

    /// Launches Music without bringing it forward, and waits until it answers and may be scripted.
    private func ensureMusic() async -> Bool {
        let player = ScriptedPlayer.music
        if !player.isRunning {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.rawValue) else { return false }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.hides = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            for _ in 0..<40 where !player.isRunning { try? await Task.sleep(for: .milliseconds(250)) }
            try? await Task.sleep(for: .seconds(1.2))  // it takes a moment to listen
        }
        guard player.isRunning else { return false }
        return await player.permission(ask: true) == .granted
    }

    /// Asks Music for its playlists, which fills `playlists`.
    public func loadPlaylists() {
        Task { [weak self] in
            guard let self, await self.ensureMusic() else { return }
            let result = ScriptedPlayer.music.run("return name of every user playlist")
            guard let result else { return }
            self.playlists = (1...max(result.numberOfItems, 1)).compactMap {
                result.numberOfItems > 0 ? result.atIndex($0)?.stringValue : nil
            }
        }
    }
}

/// The buttons that start music from the idle Media tab.
struct QuickStartRow: View {
    let quick: QuickStarts

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                row
                ScrollView(.horizontal, showsIndicators: false) { row }
            }
            if let note = quick.note {
                Text(note).themeFont(.body, .caption).foregroundStyle(.themeInk.opacity(0.55))
                    .multilineTextAlignment(.center).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: quick.note)
    }

    private var row: some View {
        HStack(spacing: 6) {
            ForEach(quick.items) { item in button(item) }
            addMenu
        }
    }

    private func button(_ item: QuickStart) -> some View {
        Button { quick.start(item) } label: { label(item) }
            .buttonStyle(PlayerPressStyle(diameter: 0))
            .contextMenu {
                if item.kind != .resume { Button("Retirer", role: .destructive) { quick.remove(item) } }
            }
            .accessibilityLabel(item.kind == .resume ? "Lancer la lecture" : "Lancer \(item.title)")
    }

    private func label(_ item: QuickStart) -> some View {
        HStack(spacing: 5) {
            ThemeSymbol(symbol(item)).themeFont(.body, size: 10, weight: .bold)
            Text(item.title).themeFont(.body, size: 11.5, weight: .semibold).lineLimit(1)
        }
        .padding(.horizontal, 11)
        .frame(height: 28)
        .themePlatter(0.12, in: Capsule())
        .contentShape(Capsule())
    }

    private func symbol(_ item: QuickStart) -> String {
        switch item.kind {
        case .resume: "play.fill"
        case .playlist: "music.note.list"
        case .link: "dot.radiowaves.left.and.right"
        }
    }

    private var addMenu: some View {
        Menu {
            Section("Playlists de ma bibliothèque") {
                if quick.playlists.isEmpty {
                    Button("Charger mes playlists", action: quick.loadPlaylists)
                } else {
                    ForEach(quick.playlists, id: \.self) { name in
                        Button(name) { quick.add(QuickStart(title: name, kind: .playlist, value: name)) }
                    }
                }
            }
            Divider()
            Button("Ajouter le lien Apple Musique copié (station, playlist…)") { quick.addCopiedLink() }
        } label: {
            ThemeSymbol("plus").themeFont(.body, size: 10, weight: .bold)
                .frame(width: 28, height: 28)
                .themePlatter(0.08, in: Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Ajouter un bouton : une playlist, ou une station avec son lien")
        .accessibilityLabel("Ajouter un bouton de lancement")
    }
}
