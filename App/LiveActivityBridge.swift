// SPDX-License-Identifier: MIT
@preconcurrency import ActivityKit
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
    private var flashes: [FeatureID: Any] = [:]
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
            guard let live else { return }
            running[feature] = nil
            Task { await live.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let state = Self.state(activity)
        if let live {
            guard live.content.state != state else { return }
            Task { await live.update(ActivityContent(state: state, staleDate: nil)) }
        } else {
            running[feature] = start(feature, state)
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
        } else {
            flashes[feature] = start(feature, state)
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

    @available(macOS 27.3, *)
    private func start(_ feature: FeatureID, _ state: IslandActivityAttributes.ContentState) -> Any? {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            refused("Live Activities are off for this app")
            return nil
        }
        do {
            let live = try ActivityKit.Activity.request(
                attributes: IslandActivityAttributes(feature: feature.rawValue),
                content: ActivityContent(state: state, staleDate: nil), pushType: nil)
            Log.features.info("Live Activity started for \(feature.rawValue, privacy: .public)")
            return live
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
