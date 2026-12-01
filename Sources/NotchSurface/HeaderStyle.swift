// SPDX-License-Identifier: MIT
import NotchTheme
import SwiftUI

/// La Gravisterie's header: soft groups, a quiet chip behind the chosen tab, its glyph in the accent.
enum SoftHeader {
    static let groupRadius: CGFloat = 12
    static let groupInset: CGFloat = 4
    /// The groups' height, and the chips' inside them.
    static let height: CGFloat = 40
    static let tabHeight: CGFloat = 40
    static let buttonWidth: CGFloat = 38
    static let buttonIcon: CGFloat = 19
    static let largestIcon: CGFloat = 21
    static let smallestIcon: CGFloat = 13
    static let labelSize: CGFloat = 13
    /// Below this width per closed tab, the open one drops its name.
    static let crowded: CGFloat = 26

    /// The tabs' glyph: as large as each tab's share of the row allows.
    static func icon(forTab width: CGFloat) -> CGFloat {
        min(max((width - 9).rounded(.down), smallestIcon), largestIcon)
    }
    /// Concentric with the group: its radius less the 2 pt the chip is inset by.
    static let chipRadius: CGFloat = 9
    static let unlit = 0.62
    /// Tabs are picked all day: the chip moves quickly and settles without a bounce.
    static let slide = Animation.spring(response: 0.26, dampingFraction: 0.9)

    static var chip: RoundedRectangle { RoundedRectangle(cornerRadius: chipRadius, style: .continuous) }
}

/// The chip behind the chosen tab or a lit button: lifted from the group by a wash of ink and a
/// hairline, brighter along the top where light would catch it.
struct SoftChip: View {
    @Environment(\.theme) private var theme

    var body: some View {
        SoftHeader.chip
            .fill(.themeInk.opacity(theme.appearance == .light ? 0.09 : 0.13))
            .overlay {
                SoftHeader.chip.strokeBorder(
                    LinearGradient(
                        colors: [theme.color(.ink).opacity(0.14), theme.color(.ink).opacity(0.04)],
                        startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
    }
}

/// A header button's feel: a faint wash under the pointer, and a slight give while it's pressed.
/// With `enabled` off it's a plain button, for every other theme.
struct HeaderButtonStyle: ButtonStyle {
    var enabled: Bool
    var lit: Bool

    func makeBody(configuration: Configuration) -> some View {
        if enabled {
            Feel(configuration: configuration, lit: lit)
        } else {
            configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
        }
    }

    private struct Feel: View {
        let configuration: Configuration
        let lit: Bool
        @State private var hovered = false
        @State private var clicks = 0
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                // A small pop on release, so a quick click is still seen.
                .keyframeAnimator(initialValue: 1.0, trigger: clicks) { glyph, scale in
                    glyph.scaleEffect(reduceMotion ? 1 : scale)
                } keyframes: { _ in
                    CubicKeyframe(1.12, duration: 0.11)
                    SpringKeyframe(1.0, duration: 0.24, spring: .init(duration: 0.24, bounce: 0.3))
                }
                .background {
                    SoftHeader.chip.fill(.themeInk.opacity(hovered && !lit ? 0.07 : 0)).padding(2)
                }
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1)
                .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.13), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovered)
                .onHover { hovered = $0 }
                .onChange(of: configuration.isPressed) { was, now in
                    if was, !now { clicks += 1 }
                }
        }
    }
}
