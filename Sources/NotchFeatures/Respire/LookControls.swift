// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// The three backgrounds La Gravisterie holds on day or night, as cards: what each is, what it does now,
/// and Auto, Jour and Nuit under the finger. Nothing here moves for long: the lit choice slides to
/// its place in a fifth of a second, and a press shrinks the button a little, so a click is felt.
struct LookControls: View {
    let look: LookOverrides

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Fond d'écran").themeFont(.body, size: 12, weight: .bold)
            ForEach(LookOverrides.Target.allCases, id: \.self) { target in
                if target != .wallpaper || look.wallpaperAvailable {
                    LookCard(look: look, target: target)
                }
            }
            Text("Un choix tient jusqu'au prochain lever ou coucher du soleil, puis l'automatique reprend.")
                .themeFont(.body, size: 10.5).foregroundStyle(.themeSecondary)
        }
        .task {
            while !Task.isCancelled {
                look.refresh()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
}

private extension LookOverrides.Target {
    var title: String {
        switch self {
        case .animated: "Fond animé"
        case .saver: "Économiseur d'écran"
        case .wallpaper: "Fond du bureau"
        }
    }

    var symbol: String {
        switch self {
        case .animated: "sparkles"
        case .saver: "display"
        case .wallpaper: "photo"
        }
    }

    var folderPrompt: String {
        self == .saver ? "Le dossier de la copie de la page pour l'économiseur" : "Le dossier qui contient la page HTML du fond animé"
    }
}

private struct LookCard: View {
    let look: LookOverrides
    let target: LookOverrides.Target

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mode: LookMode { look.mode(for: target) }

    var body: some View {
        HStack(spacing: 10) {
            ThemeSymbol(target.symbol)
                .themeFont(.body, size: 13, weight: .semibold)
                .foregroundStyle(mode == .auto ? AnyShapeStyle(.themeSecondary) : AnyShapeStyle(lookTint(mode)))
                .frame(width: 28, height: 28)
                .background(Circle().fill(.themeInk.opacity(0.07)))
                .animation(reduceMotion ? nil : LookCard.curve, value: mode)
            VStack(alignment: .leading, spacing: 1) {
                Text(target.title).themeFont(.body, size: 12, weight: .semibold)
                status
            }
            Spacer(minLength: 8)
            if look.available(target) {
                LookSegmented(selection: Binding(get: { mode }, set: { look.choose($0, for: target) }))
            } else if target != .wallpaper {
                Button(look.folder(for: target) == nil ? "Choisir le dossier…" : "Dossier introuvable…", action: chooseFolder)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.themeInk.opacity(0.06)))
        .contextMenu {
            if target != .wallpaper { Button("Changer le dossier de la page…", action: chooseFolder) }
        }
    }

    /// What it is doing now, in a line.
    @ViewBuilder private var status: some View {
        Group {
            if !look.available(target) {
                Text(target == .wallpaper ? "Le script du fond horaire n'est pas installé." : "Indique où est la page.")
            } else if let until = look.until(target) {
                Text("Forcé sur \(mode.title.lowercased()) jusqu'à \(until.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(lookTint(mode))
            } else {
                Text("Suit le soleil")
            }
        }
        .themeFont(.body, size: 10.5)
        .foregroundStyle(.themeSecondary)
        .lineLimit(1)
        .contentTransition(.opacity)
        .animation(reduceMotion ? nil : LookCard.curve, value: mode)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = target.folderPrompt
        panel.prompt = "Choisir"
        if panel.runModal() == .OK { look.setFolder(panel.url, for: target) }
    }

    /// A strong ease-out: it starts at once and settles softly.
    static let curve = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.22)
}

/// The color a held choice wears: warm for the day, deep blue for the night.
private func lookTint(_ mode: LookMode) -> Color {
    switch mode {
    case .auto: Color.secondary
    case .jour: Color(hue: 0.11, saturation: 0.85, brightness: 1.0)
    case .nuit: Color(hue: 0.64, saturation: 0.45, brightness: 1.0)
    }
}

/// Auto, Jour and Nuit with the lit one sliding between them, each with its own symbol.
private struct LookSegmented: View {
    @Binding var selection: LookMode

    @Namespace private var lit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(LookMode.allCases) { mode in
                segment(mode)
            }
        }
        .padding(2)
        .background(Capsule().fill(.themeInk.opacity(0.08)))
        .accessibilityElement(children: .contain)
    }

    private func symbol(_ mode: LookMode) -> String {
        switch mode {
        case .auto: "sun.and.horizon.fill"
        case .jour: "sun.max.fill"
        case .nuit: "moon.stars.fill"
        }
    }

    private func segment(_ mode: LookMode) -> some View {
        let on = selection == mode
        return Button {
            guard !on else { return }
            selection = mode
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol(mode)).font(.system(size: 10, weight: .semibold))
                Text(mode.title).themeFont(.body, size: 11, weight: .semibold)
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .fixedSize()
            .foregroundStyle(on ? Color.black.opacity(0.82) : Color.primary.opacity(0.7))
            .background {
                if on {
                    Capsule().fill(mode == .auto ? Color.white.opacity(0.88) : lookTint(mode))
                        .matchedGeometryEffect(id: "lit", in: lit)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PlayerPressStyle(diameter: 0))
        .animation(reduceMotion ? nil : LookCard.curve, value: selection)
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
