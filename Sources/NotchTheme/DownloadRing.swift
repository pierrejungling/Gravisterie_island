// SPDX-License-Identifier: MIT
import SwiftUI

/// A download as a ring that fills in blue, an arrow pointing down inside it, or a check once done:
/// the same mark in the closed island, the menu bar and the Downloads tab.
public struct DownloadRing: View {
    public static let blue = Color(red: 0.1, green: 0.55, blue: 1)

    let level: Double
    let done: Bool
    let side: CGFloat
    let line: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(level: Double, done: Bool = false, side: CGFloat = 19, line: CGFloat = 2.6) {
        self.level = min(max(level, 0), 1)
        self.done = done
        self.side = side
        self.line = line
    }

    public var body: some View {
        ZStack {
            Circle().stroke(Self.blue.opacity(0.28), lineWidth: line)
            Circle().trim(from: 0, to: done ? 1 : level)
                .stroke(Self.blue, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: done ? "checkmark" : "arrow.down")
                .font(.system(size: side * 0.42, weight: .heavy))
                .foregroundStyle(done ? Self.blue : .white)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: side, height: side)
        // Read every half second: a steady half-second glide joins one reading to the next.
        .animation(reduceMotion ? nil : .linear(duration: 0.5), value: level)
        .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.25), value: done)
        .accessibilityHidden(true)
    }
}
