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

    /// Au lancement, avant même que le module démarre.
    public static func releaseStaleLid() { RespireEngine.releaseStaleLid() }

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

                HStack(spacing: 8) {
                    Text(engine.status)
                        .themeFont(.body, size: 11)
                        .foregroundStyle(.themeSecondary)
                    Spacer(minLength: 0)
                    Button("Relancer", systemImage: "arrow.clockwise", action: engine.relaunch)
                        .controlSize(.small)
                }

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

    private var backgrounds: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.4).padding(.top, 4)
            LookControls(look: look)
        }
    }

    private func row(_ title: String, _ value: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 110, alignment: .leading)
            control()
            Text(value).themeFont(.mono, size: 11).foregroundStyle(.themeSecondary).frame(width: 46, alignment: .trailing)
        }
    }
}
