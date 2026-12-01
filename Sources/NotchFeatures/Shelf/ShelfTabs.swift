// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// The shelf tab's three sides: the files dropped on it, and the links and infos kept there.
struct ShelfTabs: View {
    let shelf: ShelfFeature
    let links: LinkStore
    let infos: InfoStore

    private enum Side: String { case files, links, infos }
    @AppStorage("shelf.side") private var shown = Side.files
    /// An address dropped on the tab, waiting to be named.
    @State private var dropped: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                side("Fichiers", symbol: "tray.full", .files)
                side("Liens", symbol: "link", .links)
                side("Infos", symbol: "text.badge.checkmark", .infos)
                Spacer(minLength: 0)
            }
            Group {
                switch shown {
                case .files: ShelfView(shelf: shelf)
                case .links: LinksView(store: links, dropped: $dropped)
                case .infos: InfosView(store: infos)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func side(_ title: String, symbol: String, _ wanted: Side) -> some View {
        let chosen = shown == wanted
        return Button {
            withAnimation(reduceMotion ? nil : .spring(duration: 0.26, bounce: 0.1)) { shown = wanted }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
                Text(title).themeFont(.body, size: 11.5, weight: chosen ? .semibold : .medium)
            }
            .padding(.horizontal, 12)
            .frame(height: 26)
            .foregroundStyle(chosen ? ThemeStyle.themeAccent : .themeInk.opacity(0.65))
            .background {
                if chosen {
                    Capsule().fill(.themeInk.opacity(0.12)).matchedGeometryEffect(id: "side", in: selection)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PlayerPressStyle(diameter: 0))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
