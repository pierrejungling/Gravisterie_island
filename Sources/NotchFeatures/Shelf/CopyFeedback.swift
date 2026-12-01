// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

// How "copied" looks, shared by the shelf's links and the clipboard's cards so the two can't drift:
// the tile turns into an accent tick, the line under the title says so in the accent, and the
// surface lifts with an accent border.

/// How long a copy is shown as such.
let copiedDuration = Duration.seconds(1.4)

/// What something is at a glance: its picture, else its icon, else a symbol; an accent tick once
/// copied.
struct CopyTile: View {
    var picture: NSImage?
    var icon: NSImage?
    let symbol: String
    let done: Bool
    /// Shows the whole picture on a mid gray, where a black logo and a white one both show.
    var whole = false
    var size = CGSize(width: 38, height: 38)

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        ZStack {
            shape.fill(.themeInk.opacity(0.07))
            if let picture, whole {
                shape.fill(Color(white: 0.55))
                Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit).padding(3)
            } else if let picture {
                Color.clear.overlay { Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill) }
            } else if let icon {
                Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit).frame(width: 22, height: 22)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.themeAccent)
            }
            if done {
                shape.fill(theme.color(.accent))  // opaque: a favicon would show through
                Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        // The site's own icon on the corner of its picture, to tell two pages apart from two sites.
        .overlay(alignment: .bottomTrailing) {
            if picture != nil, let icon, !done {
                Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 1)
                    .offset(x: 3, y: 3)
            }
        }
        .animation(.spring(duration: 0.25, bounce: 0.25), value: done)
    }
}

extension View {
    /// The surface of something that copies on a click. `ticked` is the clipboard's select mode,
    /// and `tint` a color given to a card.
    func copySurface(done: Bool, radius: CGFloat = 10, tint: Color? = nil, ticked: Bool = false) -> some View {
        modifier(CopySurface(done: done, radius: radius, tint: tint, ticked: ticked))
    }
}

private struct CopySurface: ViewModifier {
    let done: Bool
    let radius: CGFloat
    let tint: Color?
    let ticked: Bool

    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if let tint { shape.fill(tint) } else { shape.fill(.themeInk.opacity(done || ticked ? 0.12 : 0.06)) }
            }
            .overlay {
                shape.strokeBorder(
                    ticked ? theme.color(.accent) : done ? theme.color(.accent).opacity(0.7) : theme.color(.ink).opacity(0.08),
                    lineWidth: ticked ? 2 : 1)
            }
            .animation(.easeOut(duration: 0.18), value: done)
    }
}
