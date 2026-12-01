// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import SwiftUI

/// The ongoing activities as one item in the menu bar, which the system lays out among its own: it
/// moves with the other items instead of sitting over them.
@MainActor
final class MenuBarActivities {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let engine: NotchEngine
    private let host = NSHostingView(rootView: AnyView(EmptyView()))

    init(engine: NotchEngine) {
        self.engine = engine
        item.button?.addSubview(host)
        refresh()
    }

    deinit { MainActor.assumeIsolated { NSStatusBar.system.removeStatusItem(item) } }

    private func refresh() {
        let activities = withObservationTracking {
            engine.state.ongoings
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        host.rootView = AnyView(
            HStack(spacing: 7) {
                ForEach(activities.indices, id: \.self) { ActivityMark(activity: activities[$0]) }
            }
            .padding(.horizontal, 4).frame(height: 22).environment(\.colorScheme, .dark))
        let size = host.fittingSize
        item.length = activities.isEmpty ? 0 : size.width
        host.frame = CGRect(x: 0, y: 0, width: size.width, height: item.button?.bounds.height ?? 22)
    }
}
