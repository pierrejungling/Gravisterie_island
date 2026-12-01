// SPDX-License-Identifier: MIT
import NotchTheme
import SwiftUI

// The buttons the shelf's links and infos share.

struct ShelfChip: View {
    let symbol: String
    let title: String
    var prominent = false
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            HStack(spacing: 4) {
                MorphingSymbol(name: symbol).font(.system(size: 9.5, weight: .bold))
                Text(title).themeFont(.body, size: 11, weight: .semibold).fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .foregroundStyle(prominent ? ThemeStyle.themeOnAccent : .themeInk)
            .background { Capsule().fill(prominent ? ThemeStyle.themeAccent : .themeInk.opacity(0.1)) }
            .contentShape(Capsule())
        }
        .buttonStyle(PlayerPressStyle(diameter: 0))
    }
}

struct ShelfIconButton: View {
    let symbol: String
    let label: String
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).frame(width: 26, height: 28)
        }
        .buttonStyle(PlayerPressStyle(diameter: 26))
        .help(label)
        .accessibilityLabel(label)
    }
}

struct ShelfField: View {
    let placeholder: String
    @Binding var text: String

    @Environment(\.theme) private var theme

    var body: some View {
        TextField(placeholder, text: $text, prompt: theme.prompt(placeholder, .callout))
            .textFieldStyle(.plain)
            .themeFont(.body, size: 12)
            .takesKeyboard(true)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.themeInk.opacity(0.08)) }
    }
}

/// A row's give under a click.
struct RowGive: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.13), value: configuration.isPressed)
    }
}
