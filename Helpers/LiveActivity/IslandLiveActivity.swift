// SPDX-License-Identifier: MIT
import ActivityKit
import SwiftUI
import WidgetKit

@main
struct IslandActivities: WidgetBundle {
    var body: some Widget {
        IslandLiveActivity()
    }
}

/// The colour of each module in the island, the same as in the notch: blue for a download.
private func islandTint(_ feature: String) -> Color {
    switch feature {
    case "downloads": .blue
    case "printer": .green
    case "timer": .orange
    case "media": .pink
    case "calendar": .red
    case "agents", "usage": .purple
    case "network": .teal
    case "shelf", "clipboard": .yellow
    default: .accentColor
    }
}

/// The link that opens Gravisterie Island on the module that raised an activity.
private func openURL(_ feature: String) -> URL {
    URL(string: "ilovenotch://open?feature=\(feature)") ?? URL(fileURLWithPath: "/")
}

/// The ring and its symbol, as the island draws them.
private struct Ring: View {
    let state: IslandActivityAttributes.ContentState
    let feature: String
    var body: some View {
        ZStack {
            Circle().stroke(islandTint(feature).opacity(0.25), lineWidth: 2.5)
            if let level = state.level {
                Circle().trim(from: 0, to: level)
                    .stroke(islandTint(feature), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: state.symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(islandTint(feature))
        }
        .frame(width: 20, height: 20)
    }
}

/// The title, or the clock that replaces it.
private struct Reading: View {
    let state: IslandActivityAttributes.ContentState
    var body: some View {
        if let countdown = state.countdown {
            Text(timerInterval: Date.now...max(countdown, Date.now.addingTimeInterval(1)), countsDown: true)
                .multilineTextAlignment(.trailing)
        } else if let since = state.since {
            Text(since, style: .timer).multilineTextAlignment(.trailing)
        } else {
            Text(state.title)
        }
    }
}

struct IslandLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: IslandActivityAttributes.self) { context in
            // The menu bar version, on a Mac without the island.
            HStack(spacing: 8) {
                Ring(state: context.state, feature: context.attributes.feature)
                Reading(state: context.state).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            }
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Ring(state: context.state, feature: context.attributes.feature) }
                DynamicIslandExpandedRegion(.trailing) {
                    Reading(state: context.state).font(.system(size: 17, weight: .semibold)).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    // The system opens an activity in a larger form when it's touched; this row is
                    // what opens Gravisterie Island on its module.
                    Link(destination: openURL(context.attributes.feature)) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                if let caption = context.state.caption {
                                    Text(caption).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                }
                                if let detail = context.state.detail {
                                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                            Spacer(minLength: 0)
                            Label("Ouvrir", systemImage: "arrow.up.forward.app")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(islandTint(context.attributes.feature))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                }
            } compactLeading: {
                Ring(state: context.state, feature: context.attributes.feature)
            } compactTrailing: {
                Reading(state: context.state).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            } minimal: {
                Ring(state: context.state, feature: context.attributes.feature)
            }
            .keylineTint(islandTint(context.attributes.feature))
            .widgetURL(openURL(context.attributes.feature))
        }
    }
}
