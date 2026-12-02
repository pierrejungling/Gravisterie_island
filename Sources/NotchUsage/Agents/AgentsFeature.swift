// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import NotchFeatures
import Observation
import SwiftUI

/// One agent session, as its hook last described it.
public struct AgentSession: Identifiable, Hashable, Sendable {
    public enum State: String, Sendable {
        case working, waiting, done
    }

    /// "<tool>-<session id>", its file's name.
    public var id: String
    public var tool: AgentTool
    public var state: State
    /// The folder it works in, by name.
    public var project: String
    /// The app it runs in: a Terminal, iTerm, VS Code, and so on.
    public var app: String?
    /// The agent's process, to tell a session that ended without saying so.
    var process: pid_t?
    /// What it's waiting for, in the tool's words.
    public var detail: String?
    public var updated: Date

    /// Reads a session file: one field per line, as the hook script writes it.
    init?(id: String, contents: String, updated: Date) {
        let lines = contents.split(separator: "\n", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard lines.count >= 5, let state = State(rawValue: lines[0]),
            let tool = AgentTool(rawValue: String(id.prefix { $0 != "-" }))
        else { return nil }
        func text(_ index: Int) -> String? {
            lines.indices.contains(index) && !lines[index].isEmpty ? lines[index] : nil
        }
        self.id = id
        self.tool = tool
        self.state = state
        project = text(1).map { URL(filePath: $0).lastPathComponent } ?? tool.name
        app = text(2) ?? text(3).flatMap { Self.terminals[$0] }
        process = text(4).flatMap { pid_t($0) }
        detail = text(5) ?? text(6).map { "Wants to use \($0)" }
        self.updated = updated
    }

    init(id: String, tool: AgentTool, state: State, project: String, app: String? = nil, updated: Date) {
        self.id = id
        self.tool = tool
        self.state = state
        self.project = project
        self.app = app
        self.updated = updated
    }

    /// `TERM_PROGRAM` to bundle ID, for terminals that don't pass their bundle ID on.
    private static let terminals = [
        "Apple_Terminal": "com.apple.Terminal", "iTerm.app": "com.googlecode.iterm2", "vscode": "com.microsoft.VSCode",
        "WarpTerminal": "dev.warp.Warp-Stable", "ghostty": "com.mitchellh.ghostty", "WezTerm": "com.github.wez.wezterm",
    ]

    /// A session whose agent quit, or that hasn't been heard from in a day, is over.
    func isOver(at now: Date) -> Bool {
        if now.timeIntervalSince(updated) > 24 * 3600 { return true }
        guard let process, process > 1 else { return false }
        return kill(process, 0) != 0 && errno == ESRCH
    }
}

/// Something an agent did, one line of the tab's timeline. The hooks can't tell a run that failed
/// from one that finished, so there's no failed.
public struct AgentEvent: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        /// It took a prompt and went to work.
        case started
        /// It asked for approval.
        case asked
        case finished
    }

    public let id = UUID()
    public let kind: Kind
    /// When its hook wrote it.
    public let time: Date
    /// Its session's id, "<tool>-<session id>".
    public let session: String
    public let tool: AgentTool
    public let project: String
    public let app: String?
    /// What it asked for, in the tool's words.
    public let detail: String?
    /// How long it worked, for one that finished after the tab saw it start.
    public let took: TimeInterval?

    /// What it asked for, short: "use Bash", from Claude Code's "Claude needs your permission to use
    /// Bash" or Codex's "Wants to use Bash" (as `AgentSession` reads it). Nil for any other words.
    public var request: String? {
        guard let detail else { return nil }
        for prefix in ["Claude needs your permission to ", "Wants to "] where detail.hasPrefix(prefix) {
            return String(detail.dropFirst(prefix.count))
        }
        return nil
    }
}

/// Agent status: what Claude Code and Codex are doing in their terminals. Their own hooks (added
/// only when the user connects a tool, see `AgentHooks`) write a small file per session; this
/// watches that folder for changes, so nothing runs between events. While an agent waits for
/// approval, the closed notch says so until it's answered; when one finishes while its app is in
/// the background, the notch says that too. The GitHub build only: hooks don't fit the App Sandbox.
@MainActor
@Observable
public final class AgentsFeature: NotchFeature {
    public let id = FeatureID.agents
    public var phase: FeaturePhase = .stopped {
        didSet { if phase != oldValue { update() } }
    }
    /// Waiting ones first, then newest first.
    public private(set) var sessions: [AgentSession] = []
    /// What the agents did, newest first: the last day, at most 50 events, in memory only.
    public private(set) var events: [AgentEvent] = []
    /// Tools with the notch's hooks in their settings.
    public private(set) var connected: Set<AgentTool> = []
    /// Why the last connect or disconnect failed.
    public private(set) var failure: String?
    /// Per-feature setting: a live activity when an agent finishes while its app is in the background.
    public var announcesDone: Bool {
        didSet { defaults.set(announcesDone, forKey: Self.announceKey) }
    }
    /// Per-feature setting: the small pill while an agent works.
    public var showsWorking: Bool {
        didSet {
            defaults.set(showsWorking, forKey: Self.workingKey)
            if watcher != nil { refreshPill() }
        }
    }
    /// Raised when an agent finishes.
    @ObservationIgnored public var onActivity: ((Activity) -> Void)?
    /// Agents waiting for approval, for the closed notch; nil when none is.
    @ObservationIgnored public var onOngoing: ((Activity?) -> Void)?
    /// Whether an agent is at work, shown in the notch or not: what keeps the Mac awake.
    @ObservationIgnored public var onBusy: ((Bool) -> Void)?

    let hooks: AgentHooks
    private static let announceKey = "agents.announcesDone"
    private static let workingKey = "agents.showsWorking"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var shownWaiting: Activity?
    /// Sessions that finished and haven't been looked at, with when their notice runs out.
    @ObservationIgnored private var unseen: [String: Date] = [:]
    /// When each session now at work began its turn; a question along the way doesn't restart it.
    @ObservationIgnored private var started: [String: Date] = [:]
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var activation: NSObjectProtocol?
    /// How long "Terminé" waits to be seen, and how long it shows when its app is already in front.
    static let doneStays: TimeInterval = 600
    static let doneInFront: TimeInterval = 20
    /// A session silent this long while "working" was likely interrupted: its hooks say nothing then.
    static let workingGoesQuiet: TimeInterval = 2 * 3600

    public convenience init(defaults: UserDefaults = .standard) {
        self.init(hooks: AgentHooks(), defaults: defaults)
    }

    init(hooks: AgentHooks, defaults: UserDefaults) {
        self.hooks = hooks
        self.defaults = defaults
        announcesDone = defaults.object(forKey: Self.announceKey) as? Bool ?? true
        showsWorking = defaults.object(forKey: Self.workingKey) as? Bool ?? true
    }

    public var view: some View { AgentsView(agents: self) }

    /// Tools that are on this Mac, which can be connected.
    public var available: [AgentTool] { AgentTool.allCases.filter { hooks.isPresent($0) || connected.contains($0) } }

    /// Whether the session folder is being watched.
    var isWatching: Bool { watcher != nil }

    public func connect(_ tool: AgentTool) { change { try hooks.install(tool) } }

    public func disconnect(_ tool: AgentTool) { change { try hooks.uninstall(tool) } }

    /// Looks at the tools' settings again, which the user may have edited by hand.
    public func refreshConnected() {
        connected = Set(AgentTool.allCases.filter(hooks.isInstalled))
        if !connected.isEmpty { hooks.refreshScript() }
    }

    /// Brings the app the session runs in forward. Through Launch Services, like opening Calendar
    /// from its tab: the notch's app is never active, and macOS ignores activation requests from
    /// apps that aren't.
    public func open(_ session: AgentSession) { open(app: session.app) }

    /// Brings forward the app an event's session ran in, even once the session is over.
    public func open(_ event: AgentEvent) { open(app: event.app) }

    private func open(app: String?) {
        guard let app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Whether `event` is an ask its agent is still waiting on: its session's latest write.
    public func needsYou(_ event: AgentEvent) -> Bool {
        event.kind == .asked
            && sessions.contains { $0.id == event.session && $0.state == .waiting && $0.updated == event.time }
    }

    /// Forgets a session, for one whose agent ended without saying so.
    public func clear(_ session: AgentSession) {
        try? FileManager.default.removeItem(at: hooks.states.appending(path: session.id))
        reload(announcing: false)
    }

    private func change(_ action: () throws -> Void) {
        do {
            try action()
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
        update()
    }

    /// Watches the session folder while a tool is connected and the notch runs; stopped, it lets
    /// go of everything.
    private func update() {
        refreshConnected()
        guard phase != .stopped, !connected.isEmpty else {
            watcher?.cancel()
            watcher = nil
            sessions = []
            events = []
            unseen = [:]
            started = [:]
            expiry?.cancel()
            if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
            activation = nil
            showWaiting(nil)
            onBusy?(false)
            return
        }
        if watcher == nil { watch() }
        if activation == nil {
            // Going to an agent's app is seeing what it finished.
            activation = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                let app = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                    .bundleIdentifier
                MainActor.assumeIsolated { self?.saw(app) }
            }
        }
        reload(announcing: false)
    }

    /// A new, renamed, or removed session file changes the folder; the hook script renames each
    /// file into place, so every update is one of those.
    private func watch() {
        try? FileManager.default.createDirectory(at: hooks.states, withIntermediateDirectories: true)
        let folder = Darwin.open(hooks.states.path, O_EVTONLY)
        guard folder >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: folder, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.reload(announcing: true) }
        }
        source.setCancelHandler { close(folder) }
        source.resume()
        watcher = source
    }

    /// Reads every session again, drops the ones that are over, and tells the notch what changed.
    func reload(announcing: Bool, now: Date = .now) {
        let fileManager = FileManager.default
        let files =
            (try? fileManager.contentsOfDirectory(
                at: hooks.states, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var found: [AgentSession] = []
        for file in files where !file.lastPathComponent.hasPrefix(".") {
            guard let contents = try? String(contentsOf: file, encoding: .utf8),
                let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                let session = AgentSession(id: file.lastPathComponent, contents: contents, updated: modified)
            else { continue }
            if session.isOver(at: now) {
                try? fileManager.removeItem(at: file)
            } else {
                found.append(session)
            }
        }
        // Waiting ones first, since those need the user; then the latest news.
        found.sort { ($0.state == .waiting ? 1 : 0, $0.updated) > ($1.state == .waiting ? 1 : 0, $1.updated) }
        let before = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        sessions = found
        record(found, since: before, now: now)
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        unseen = unseen.filter { id, _ in found.contains { $0.id == id && $0.state == .done } }
        started = Dictionary(
            uniqueKeysWithValues: found.filter { $0.state != .done }.map { ($0.id, started[$0.id] ?? $0.updated) })
        if announcing, announcesDone {
            // Only a session seen working finishes; one found already done is old news.
            for session in found where session.state == .done {
                guard let previous = before[session.id]?.state, previous != .done else { continue }
                unseen[session.id] = now.addingTimeInterval(
                    session.app == front ? Self.doneInFront : Self.doneStays)
                guard session.app != front else { continue }
                onActivity?(
                    Activity(
                        feature: .agents, symbol: "checkmark", title: session.project, duration: .seconds(4),
                        caption: "Terminé"))
            }
        }
        refreshPill(now: now)
    }

    /// The user brought `app` forward.
    func saw(_ app: String?) {
        let seen = sessions.filter { $0.app == app }.map(\.id)
        guard seen.contains(where: { unseen[$0] != nil }) else { return }
        for id in seen { unseen[id] = nil }
        refreshPill()
    }

    /// Shows what matters most right now, and comes back when a "Terminé" runs out.
    private func refreshPill(now: Date = .now) {
        unseen = unseen.filter { $0.value > now }
        onBusy?(sessions.contains { $0.state == .working && now.timeIntervalSince($0.updated) < Self.workingGoesQuiet })
        showWaiting(
            Self.status(
                in: sessions, unseen: Set(unseen.keys), showsWorking: showsWorking, now: now, started: started))
        expiry?.cancel()
        guard let next = unseen.values.min() else { return }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSince(now))))
            guard !Task.isCancelled else { return }
            self?.refreshPill()
        }
    }

    /// Adds each session the hook wrote since the last look to the timeline, at the time it wrote;
    /// the first look adds every session as it stands. An answered ask isn't news of its own: it just
    /// stops waiting.
    private func record(_ found: [AgentSession], since before: [String: AgentSession], now: Date) {
        for session in found.sorted(by: { $0.updated < $1.updated }) {
            let previous = before[session.id]
            guard previous?.state != session.state || previous?.updated != session.updated,
                !(previous?.state == .waiting && session.state == .working)
            else { continue }
            let kind: AgentEvent.Kind =
                switch session.state {
                case .working: .started
                case .waiting: .asked
                case .done: .finished
                }
            // Its latest start, if the tab saw one since it last finished.
            let start = events.prefix { !($0.session == session.id && $0.kind == .finished) }
                .first { $0.session == session.id && $0.kind == .started }
            events.append(
                AgentEvent(
                    kind: kind, time: session.updated, session: session.id, tool: session.tool,
                    project: session.project, app: session.app, detail: kind == .asked ? session.detail : nil,
                    took: kind == .finished ? start.map { session.updated.timeIntervalSince($0.time) } : nil))
        }
        let dayAgo = now.addingTimeInterval(-24 * 3600)
        events = Array(events.sorted { $0.time > $1.time }.prefix { $0.time > dayAgo }.prefix(50))
    }

    /// The closed notch's reminder that agents are waiting for approval: the project when it's one.
    static func waiting(in sessions: [AgentSession]) -> Activity? {
        let waiting = sessions.filter { $0.state == .waiting }
        guard let first = waiting.first else { return nil }
        let title = waiting.count == 1 ? first.project : "\(waiting.count) waiting"
        return Activity(
            feature: .agents, symbol: "hand.raised.fill", title: title, duration: .zero,
            caption: waiting.count == 1 ? "Action requise" : "\(waiting.count) actions requises")
    }

    /// What the closed notch keeps showing: a question first, then a result not yet seen, then
    /// work under way; with none of those, nothing.
    static func status(
        in sessions: [AgentSession], unseen: Set<String>, showsWorking: Bool, now: Date,
        started: [String: Date] = [:]
    ) -> Activity? {
        if let waiting = waiting(in: sessions) { return waiting }
        if let done = sessions.first(where: { unseen.contains($0.id) }) {
            return Activity(
                feature: .agents, symbol: "checkmark", title: done.project, duration: .zero, caption: "Terminé")
        }
        guard showsWorking,
            let working = sessions.first(where: {
                $0.state == .working && now.timeIntervalSince($0.updated) < workingGoesQuiet
            })
        else { return nil }
        return Activity(
            feature: .agents, symbol: "ellipsis", title: working.project, duration: .zero,
            since: started[working.id] ?? working.updated)
    }

    private func showWaiting(_ activity: Activity?) {
        guard activity != shownWaiting else { return }
        shownWaiting = activity
        onOngoing?(activity)
    }
}
