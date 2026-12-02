// SPDX-License-Identifier: MIT
import NotchCore
import NotchTheme
import SwiftUI

/// Drives the lit Apple logo, as the standalone Respire app does. Its engine runs for as long as the
/// tab is enabled, on screen or not; it relies on a private CoreBrightness API.
@MainActor
@Observable
public final class RespireFeature: NotchFeature {
    public let id = FeatureID.respire
    public var phase: FeaturePhase = .stopped
    let engine = RespireEngine()
    /// The animated background and the desktop picture, held on day or night.
    let look = LookOverrides()

    public var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            isEnabled ? engine.start() : engine.shutdown()
        }
    }

    public init() {}

    public var view: some View { RespireView(engine: engine, look: look) }
}

struct RespireView: View {
    @Bindable var engine: RespireEngine
    let look: LookOverrides
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { space in
            // What the controls leave of the height goes to the preview, a logo and its curve that
            // grow with the notch.
            content(previewHeight: min(max(space.size.height - 380, 70), 170))
        }
    }

    private func content(previewHeight: CGFloat) -> some View {
        ScrollView {  // a small notch can't hold every control at once
            VStack(alignment: .leading, spacing: 10) {
                RespirePreview(engine: engine, height: previewHeight)
                Picker("Mode", selection: $engine.mode) {
                    ForEach(RespireMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: .infinity)

                if engine.mode == .breathe || engine.mode == .steady {
                    row(engine.mode == .breathe ? "Luminosité max" : "Luminosité", "\(Int(engine.maxLevel * 100)) %") {
                        Slider(value: $engine.maxLevel, in: 0.05...1)
                    }
                }
                if engine.mode == .breathe {
                    row("Luminosité min", "\(Int(engine.minLevel * 100)) %") {
                        Slider(value: $engine.minLevel, in: 0...max(0.01, engine.maxLevel - 0.05))
                    }
                    row("Respiration", String(format: "%.1f s", engine.period)) {
                        Slider(value: $engine.period, in: 1...12)
                    }
                }

                Toggle("Allumer capot fermé (Mac éveillé)", isOn: $engine.glowWhenClosed)
                Toggle("Sur batterie : comportement d'origine", isOn: $engine.automaticOnBattery)

                Text(engine.status)
                    .themeFont(.body, size: 11)
                    .foregroundStyle(.themeSecondary)

                backgrounds
            }
            .themeFont(.body, size: 12)
            .toggleStyle(.checkbox)
            .tint(theme.color(.accent))
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Backgrounds

    /// Day or night held on La Gravisterie's backgrounds, until the sun changes.
    private var backgrounds: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.4).padding(.top, 4)
            Text("Fond d'écran").themeFont(.body, size: 12, weight: .bold)
            lookRow("Fond animé et économiseur", target: .animated, available: look.animatedAvailable) {
                HStack(spacing: 8) {
                    Text(look.animatedFolder.map { "Page : \($0.lastPathComponent)" } ?? "Choisis le dossier de la page du fond animé.")
                        .themeFont(.body, size: 10.5).foregroundStyle(.themeSecondary).lineLimit(1)
                    Button(look.animatedFolder == nil ? "Choisir…" : "Changer…", action: chooseFolder)
                        .controlSize(.small)
                }
            }
            if look.wallpaperAvailable {
                lookRow("Fond du bureau", target: .wallpaper, available: true) { EmptyView() }
            }
            Text("Un choix tient jusqu'au prochain lever ou coucher du soleil, puis l'automatique reprend.")
                .themeFont(.body, size: 10.5).foregroundStyle(.themeSecondary)
        }
        .task {
            while !Task.isCancelled {
                look.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func lookRow(
        _ title: String, target: LookOverrides.Target, available: Bool, @ViewBuilder _ extra: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Text(title).frame(width: 170, alignment: .leading)
                Picker(
                    title, selection: Binding(get: { look.mode(for: target) }, set: { look.choose($0, for: target) })
                ) {
                    ForEach(LookMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 230)
                .disabled(!available)
            }
            extra().padding(.leading, 180)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Le dossier qui contient la page HTML du fond animé"
        panel.prompt = "Choisir"
        if panel.runModal() == .OK { look.setAnimatedFolder(panel.url) }
    }

    private func row(_ title: String, _ value: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 110, alignment: .leading)
            control()
            Text(value).themeFont(.mono, size: 11).foregroundStyle(.themeSecondary).frame(width: 46, alignment: .trailing)
        }
    }
}
