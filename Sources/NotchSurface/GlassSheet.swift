// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// The open island's glass, behind a window of its own: the desktop blurred and kept live, a veil of
/// the theme's color as strong as the Transparency setting asks, Liquid Glass on macOS 26, and the
/// contour lines. The window has to be clear for it. Reduce Transparency and Increase Contrast get a
/// solid sheet instead.
public struct GlassSheet: View {
    let theme: Theme
    let veil: Double
    let solid: Color

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    public init(theme: Theme, veil: Double, solid: Color) {
        self.theme = theme
        self.veil = veil
        self.solid = solid
    }

    public var body: some View {
        let glass = !reduceTransparency && contrast != .increased
        ZStack {
            if glass {
                Blur(light: theme.appearance == .light)
                theme.surface.color.color.opacity(veil)
                if #available(macOS 26, *) {
                    Color.clear.glassEffect(.clear, in: Rectangle())
                }
            } else {
                solid
            }
            if let pattern = theme.surface.pattern, pattern.kind == .topo,
                UserDefaults.standard.object(forKey: "gravisterie.lignes") as? Bool ?? true
            {
                TopoBackground(color: pattern.color.color, cell: pattern.spacing, opacity: glass ? 0.09 : 0.15)
            }
        }
        .ignoresSafeArea()
    }

    private struct Blur: NSViewRepresentable {
        let light: Bool

        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = .hudWindow
            view.blendingMode = .behindWindow
            view.state = .active
            view.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            return view
        }

        func updateNSView(_ view: NSVisualEffectView, context: Context) {}
    }
}
