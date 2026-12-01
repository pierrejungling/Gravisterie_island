// SPDX-License-Identifier: MIT
import NotchTheme
import SwiftUI

/// The logo as it is right now, glowing at its real level, beside the last seconds of that level.
/// It reads the level 20 times a second, only while the tab is on screen.
struct RespirePreview: View {
    let engine: RespireEngine
    /// How tall the preview is: the logo grows with it.
    var height: CGFloat = 70

    @Environment(\.theme) private var theme
    @State private var samples: [Double] = []
    @State private var level = 0.0

    /// Ten seconds at 20 readings a second.
    private static let count = 200

    var body: some View {
        HStack(spacing: 16) {
            // White like the real one, with nothing behind it. By day, a soft shade keeps its edge.
            ZStack {
                Image(systemName: "apple.logo")
                    .foregroundStyle(theme.color(.ink).opacity(0.16))
                Image(systemName: "apple.logo")
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(theme.appearance == .light ? 0.45 : 0), radius: 2)
                    .shadow(color: .white.opacity(0.8 * level), radius: 3 + 12 * level)
                    .opacity(level)
            }
            .font(.system(size: height * 0.77))
            .frame(width: height * 1.15)

            Canvas { context, size in
                guard samples.count > 1 else { return }
                let step = size.width / Double(Self.count - 1)
                let start = size.width - step * Double(samples.count - 1)
                var line = Path()
                for (index, value) in samples.enumerated() {
                    let point = CGPoint(x: start + step * Double(index), y: 3 + (size.height - 6) * (1 - value))
                    index == 0 ? line.move(to: point) : line.addLine(to: point)
                }
                var area = line
                area.addLine(to: CGPoint(x: size.width, y: size.height))
                area.addLine(to: CGPoint(x: start, y: size.height))
                area.closeSubpath()
                context.fill(area, with: .color(theme.color(.accent).opacity(0.14)))
                context.stroke(line, with: .color(theme.color(.accent)), lineWidth: 1.5)
            }
            .frame(maxWidth: .infinity)

            Text("\(Int((level * 100).rounded())) %")
                .themeFont(.mono, size: 12)
                .foregroundStyle(.themeSecondary)
                .frame(width: 44, alignment: .trailing)
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Niveau du logo : \(Int((level * 100).rounded())) %")
        .task {
            while !Task.isCancelled {
                if let now = engine.logoLevel {
                    level = min(max(now, 0), 1)
                    samples.append(level)
                    samples.removeFirst(max(samples.count - Self.count, 0))
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}
