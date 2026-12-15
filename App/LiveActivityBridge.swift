// SPDX-License-Identifier: MIT
@preconcurrency import ActivityKit
import AppKit
import Foundation
import NotchCore

/// Hands the modules' activities to the system's Dynamic Island (macOS 27.3 and later), which the
/// built-in screen of a recent MacBook Pro has. The widget extension in the app draws them: an
/// ongoing activity lasts as long as its module says, a short one for its few seconds.
@MainActor
final class LiveActivityBridge {
    /// Whether this macOS has Live Activities for Mac at all.
    static var isSupported: Bool {
        if #available(macOS 27.3, *) { return true }
        return false
    }

    /// Called when the system refuses an activity: the notch then draws its own again.
    var onRefused: (() -> Void)?

    private var running: [FeatureID: Any] = [:]
    /// The modules whose activity is being requested, with the newest state wanted meanwhile.
    private var starting: Set<FeatureID> = []
    private var flashes: [FeatureID: Any] = [:]
    private var flashStarting: Set<FeatureID> = []
    private var flashEnds: [FeatureID: Task<Void, Never>] = [:]
    /// The newest state not yet sent, and when the last one went: the system limits how often one
    /// activity may change, and a download ticks twice a second.
    private var waiting: [FeatureID: NotchCore.Activity?] = [:]
    private var lastSent: [FeatureID: Date] = [:]
    private var lastError: String?

    private static let spacing: TimeInterval = 1

    // MARK: Ongoing

    /// Shows, updates, or ends (nil) the module's ongoing activity.
    func set(_ activity: NotchCore.Activity?, for feature: FeatureID) {
        guard Self.isSupported else { return }
        if activity == nil || running[feature] == nil {
            waiting[feature] = nil
            send(activity, for: feature)
            return
        }
        let wait = Self.spacing - Date.now.timeIntervalSince(lastSent[feature] ?? .distantPast)
        if wait <= 0 {
            waiting[feature] = nil
            send(activity, for: feature)
            return
        }
        let first = waiting[feature] == nil
        waiting[feature] = .some(activity)
        guard first else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, let pending = waiting.removeValue(forKey: feature) else { return }
            send(pending, for: feature)
        }
    }

    private func send(_ activity: NotchCore.Activity?, for feature: FeatureID) {
        guard #available(macOS 27.3, *) else { return }
        lastSent[feature] = .now
        let live = running[feature] as? ActivityKit.Activity<IslandActivityAttributes>
        guard let activity else {
            if starting.contains(feature) { waiting[feature] = .some(nil) }
            guard let live else { return }
            running[feature] = nil
            Task { await live.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let state = Self.state(activity)
        if let live {
            guard live.content.state != state else { return }
            Task { await live.update(ActivityContent(state: state, staleDate: nil)) }
        } else if starting.contains(feature) {
            waiting[feature] = .some(activity)
        } else {
            starting.insert(feature)
            Task { [weak self] in
                let live = await self?.start(feature, state)
                guard let self else { return }
                starting.remove(feature)
                running[feature] = live
                if let latest = waiting.removeValue(forKey: feature) { send(latest, for: feature) }
            }
        }
    }

    // MARK: Short

    /// Shows a short activity for its few seconds. One with no module, such as the volume or the
    /// battery, stays with the notch: the system already has its own for those.
    func flash(_ activity: NotchCore.Activity) {
        guard #available(macOS 27.3, *), let feature = activity.feature else { return }
        let state = Self.state(activity)
        let seconds = min(max(Double(activity.duration.components.seconds), 2), 8)
        if let live = flashes[feature] as? ActivityKit.Activity<IslandActivityAttributes> {
            if live.content.state != state { Task { await live.update(ActivityContent(state: state, staleDate: nil)) } }
        } else if !flashStarting.contains(feature) {
            flashStarting.insert(feature)
            Task { [weak self] in
                let live = await self?.start(feature, state)
                self?.flashStarting.remove(feature)
                self?.flashes[feature] = live
            }
        }
        flashEnds[feature]?.cancel()
        flashEnds[feature] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            if let live = flashes.removeValue(forKey: feature) as? ActivityKit.Activity<IslandActivityAttributes> {
                await live.end(nil, dismissalPolicy: .immediate)
            }
            flashEnds[feature] = nil
        }
    }

    // MARK: The system

    @available(macOS 27.3, *)
    private static func state(_ activity: NotchCore.Activity) -> IslandActivityAttributes.ContentState {
        .init(
            symbol: activity.symbol, title: activity.title, level: activity.level, detail: activity.detail,
            caption: activity.caption, countdown: activity.countdown, since: activity.since)
    }

    /// Starts the activity. The system only takes a new one from the app in front, which an app with
    /// no Dock icon seldom is: when it says so, Island steps forward for the moment the request takes
    /// and hands the keyboard back.
    @available(macOS 27.3, *)
    private func start(_ feature: FeatureID, _ state: IslandActivityAttributes.ContentState) async -> Any? {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            refused("Live Activities are off for this app")
            return nil
        }
        let attributes = IslandActivityAttributes(feature: feature.rawValue)
        let content = ActivityContent(state: state, staleDate: nil)
        func request() throws -> ActivityKit.Activity<IslandActivityAttributes> {
            try ActivityKit.Activity.request(attributes: attributes, content: content, pushType: nil)
        }
        do {
            let live = try request()
            Log.features.info("Live Activity started for \(feature.rawValue, privacy: .public)")
            return live
        } catch ActivityAuthorizationError.visibility {
            let previous = NSWorkspace.shared.frontmostApplication
            let borrowed = previous?.processIdentifier != ProcessInfo.processInfo.processIdentifier
            if borrowed {
                NSApp.activate()
                for _ in 0..<10 where !NSApp.isActive { try? await Task.sleep(for: .milliseconds(30)) }
            }
            defer { if borrowed { previous?.activate() } }
            do {
                let live = try request()
                Log.features.info("Live Activity started for \(feature.rawValue, privacy: .public), in front")
                return live
            } catch {
                refused("Live Activity refused in front: \(error.localizedDescription)")
                return nil
            }
        } catch {
            refused("Live Activity refused: \(error.localizedDescription)")
            return nil
        }
    }

    /// One line per distinct failure, so a retry doesn't flood the log.
    private func refused(_ message: String) {
        onRefused?()
        guard message != lastError else { return }
        lastError = message
        Log.features.error("\(message, privacy: .public)")
    }
}
