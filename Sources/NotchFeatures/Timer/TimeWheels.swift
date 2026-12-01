// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// One wheel: numbers in a column that scroll and settle on one, the chosen one between two faded
/// neighbors. Dragging, the scroll wheel, a trackpad swipe or a click on a neighbor all move it, and
/// each step ticks on a trackpad.
struct WheelColumn: View {
    let range: ClosedRange<Int>
    @Binding var selection: Int
    let unit: String
    var large = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position: Int?

    init(range: ClosedRange<Int>, selection: Binding<Int>, unit: String, large: Bool = false) {
        self.range = range
        _selection = selection
        self.unit = unit
        self.large = large
        _position = State(initialValue: selection.wrappedValue)
    }
    private var row: CGFloat { large ? 30 : 22 }
    /// Rows in view: the chosen one and its neighbors.
    private var rows: CGFloat { large ? 5 : 3 }

    var body: some View {
        ZStack(alignment: .trailing) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(range), id: \.self) { value in
                        Text(String(format: "%02d", value))
                            .themeFont(.numbers, size: large ? 24 : 17, weight: value == selection ? .semibold : .regular, design: .rounded)
                            .monospacedDigit()
                            .opacity(value == selection ? 1 : 0.4)
                            .padding(.trailing, large ? 20 : 14)
                            .frame(maxWidth: .infinity, minHeight: row, maxHeight: row)
                            .contentShape(Rectangle())
                            .onTapGesture { choose(value) }
                            .id(value)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.vertical, row * (rows - 1) / 2, for: .scrollContent)
            .scrollPosition(id: $position, anchor: .top)
            .scrollTargetBehavior(.viewAligned)
            .frame(width: large ? 64 : 50, height: row * rows)
            .mask {
                LinearGradient(
                    stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3),
                            .init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                    startPoint: .top, endPoint: .bottom)
            }
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.themeInk.opacity(0.08))
                    .frame(height: row).allowsHitTesting(false)
            }
            // The unit rides beside the chosen number, which sits at the middle row.
            Text(unit).themeFont(.body, size: large ? 11 : 9.5, weight: .medium).foregroundStyle(.themeInk.opacity(0.55))
                .padding(.trailing, 5).allowsHitTesting(false)
        }
        .onChange(of: position) { _, new in if let new, new != selection { selection = new } }
        .onChange(of: selection) { _, new in if position != new { position = new } }
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityElement()
        .accessibilityLabel(unit)
        .accessibilityValue("\(selection)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: selection = min(selection + 1, range.upperBound)
            case .decrement: selection = max(selection - 1, range.lowerBound)
            @unknown default: break
            }
        }
    }

    private func choose(_ value: Int) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { position = value }
        selection = value
    }
}

/// Hours, minutes and, for a timer, seconds.
struct TimeWheels: View {
    @Binding var hours: Int
    @Binding var minutes: Int
    var seconds: Binding<Int>?
    var large = false

    var body: some View {
        HStack(spacing: large ? 8 : 4) {
            WheelColumn(range: 0...23, selection: $hours, unit: "h", large: large)
            WheelColumn(range: 0...59, selection: $minutes, unit: "min", large: large)
            if let seconds { WheelColumn(range: 0...59, selection: seconds, unit: "s", large: large) }
        }
    }
}
