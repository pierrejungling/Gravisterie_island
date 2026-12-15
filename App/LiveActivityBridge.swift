// SPDX-License-Identifier: MIT
@preconcurrency import ActivityKit
import Foundation
import NotchCore

/// Hands a module's ongoing activity to the system's Dynamic Island (macOS 27.3 and later), which
/// the MacBook Pro's built-in screen has. The widget extension in the app draws it.
@MainActor
final class LiveActivityBridge {
    private var running: [FeatureID: Any] = [:]
    private var lastError: String?

    /// Shows, updates, or ends (nil) the module's activity.
    func set(_ activity: NotchCore.Activity?, for feature: FeatureID) {
        guard #available(macOS 27.3, *) else { return }
        apply(activity, for: feature)
    }

    @available(macOS 27.3, *)
    private func apply(_ activity: NotchCore.Activity?, for feature: FeatureID) {
        let live = running[feature] as? ActivityKit.Activity<IslandActivityAttributes>
        guard let activity else {
            guard let live else { return }
            running[feature] = nil
            Task { await live.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let state = IslandActivityAttributes.ContentState(
            symbol: activity.symbol, title: activity.title, level: activity.level,
            detail: activity.detail, caption: activity.caption)
        let content = ActivityContent(state: state, staleDate: nil)
        if let live {
            guard live.content.state != state else { return }
            Task { await live.update(content) }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            note("Live Activities are off for this app")
            return
        }
        do {
            running[feature] = try ActivityKit.Activity.request(
                attributes: IslandActivityAttributes(feature: feature.rawValue), content: content, pushType: nil)
            Log.features.info("Live Activity started for \(feature.rawValue, privacy: .public)")
        } catch {
            note("Live Activity refused: \(error.localizedDescription)")
        }
    }

    /// One line per distinct failure, so a retry every half second doesn't flood the log.
    private func note(_ message: String) {
        guard message != lastError else { return }
        lastError = message
        Log.features.error("\(message, privacy: .public)")
    }
}
