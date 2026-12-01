// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// The shelf tab's three sides: links, infos, and files. The files side also holds the tray where
/// files dropped on the notch wait.
struct ShelfTabs: View {
    let shelf: ShelfFeature
    let links: LinkStore
    let infos: InfoStore
    let library: FileStore

    private enum Side: String { case files, links, infos }
    @AppStorage("shelf.side") private var shown = Side.links
    @AppStorage("shelf.showsTray") private var showsTray = false
    /// An address dropped on the tab, waiting to be named.
    @State private var dropped: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                side("Liens", symbol: "link", .links)
                side("Infos", symbol: "text.badge.checkmark", .infos)
                side("Fichiers", symbol: "folder", .files)
                Spacer(minLength: 0)
            }
            Group {
                switch shown {
                case .files where showsTray:
                    VStack(alignment: .leading, spacing: 6) {
                        ShelfChip(symbol: "chevron.left", title: "Mes fichiers") { showsTray = false }
                        ShelfView(shelf: shelf)
                    }
                case .files:
                    FilesView(store: library, dropped: shelf.items.count) { showsTray = true }
                case .links: LinksView(store: links, dropped: $dropped, keep: shelf.add)
                case .infos: InfosView(store: infos)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Files dropped on the notch show where they landed.
        .onChange(of: shelf.items.count) { before, after in
            guard after > before else { return }
            shown = .files
            showsTray = true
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
