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

/// The ring and its symbol, as the island draws them: blue for a download.
private struct Ring: View {
    let state: IslandActivityAttributes.ContentState
    var body: some View {
        ZStack {
            Circle().stroke(Color.blue.opacity(0.25), lineWidth: 2.5)
            if let level = state.level {
                Circle().trim(from: 0, to: level)
                    .stroke(Color.blue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: state.symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(Color.blue)
        }
        .frame(width: 20, height: 20)
    }
}

struct IslandLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: IslandActivityAttributes.self) { context in
            // The menu bar version, on a Mac without the island.
            HStack(spacing: 8) {
                Ring(state: context.state)
                Text(context.state.title).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            }
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Ring(state: context.state) }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.title).font(.system(size: 17, weight: .semibold)).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let caption = context.state.caption {
                            Text(caption).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        }
                        if let detail = context.state.detail {
                            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Ring(state: context.state)
            } compactTrailing: {
                Text(context.state.title).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            } minimal: {
                Ring(state: context.state)
            }
            .keylineTint(.blue)
            .widgetURL(URL(string: "ilovenotch://open?feature=\(context.attributes.feature)"))
        }
    }
}
