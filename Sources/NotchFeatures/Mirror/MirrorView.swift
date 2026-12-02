// SPDX-License-Identifier: MIT
import AVFoundation
import NotchTheme
import SwiftUI

/// The mirror tab: the camera, or the step it needs first.
struct MirrorView: View {
    let mirror: MirrorFeature

    var body: some View {
        switch mirror.access {
        case .notDetermined:
            FeatureUnavailableView(
                symbol: "web.camera", title: "Un miroir dans l'île",
                message: "La caméra ne s'allume que tant que cet onglet est ouvert. Rien n'est enregistré.",
                action: ("Continuer", mirror.requestAccess))  // App Review 5.1.1(iv): not "Allow"
        case .denied:
            FeatureUnavailableView(
                symbol: "video.slash", title: "L'accès à la caméra est coupé",
                message: "Autorise Gravisterie Island dans Réglages Système › Confidentialité et sécurité › Caméra.",
                action: ("Ouvrir la confidentialité", { NSWorkspace.shared.open(.privacySettings("Privacy_Camera")) }))
        case .granted where mirror.cameraMissing:
            FeatureUnavailableView(
                symbol: "video.slash", title: "Aucune caméra", message: "Branche une caméra, puis réessaie.",
                action: ("Réessayer", mirror.restart))
        case .granted:
            MirrorStage(mirror: mirror, loading: !mirror.isRunning) {
                CameraPreview(session: mirror.camera.session)
            }
        }
    }
}

/// The camera across the tab, framed like a viewfinder in La Gravisterie's lines: thin edge, corner
/// brackets in the accent, the camera's name in mono, and the framing guides when asked for. Under it,
/// one row of controls. Nothing moves on its own: a change eases in a fifth of a second.
struct MirrorStage<Picture: View>: View {
    let mirror: MirrorFeature
    /// The camera is starting: a small spinner over the picture.
    var loading = false
    @ViewBuilder let picture: Picture

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static var curve: Animation { .timingCurve(0.23, 1, 0.32, 1, duration: 0.2) }
    private var motion: Animation? { reduceMotion ? nil : Self.curve }

    var body: some View {
        VStack(spacing: 8) {
            viewfinder
            ViewThatFits(in: .horizontal) {
                controls(labels: true)
                controls(labels: false)
            }
        }
        .animation(motion, value: mirror.mirrored)
        .animation(motion, value: mirror.zoom)
        .animation(motion, value: mirror.guides)
        .animation(motion, value: mirror.fillLight)
    }

    // MARK: The picture

    private var viewfinder: some View {
        let frame = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return picture
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(x: (mirror.mirrored ? -1 : 1) * mirror.zoom, y: mirror.zoom)
            .clipShape(frame)
            .overlay { guides.clipShape(frame).allowsHitTesting(false) }
            .overlay { frame.strokeBorder(.themeInk.opacity(0.22), lineWidth: 1) }
            .overlay { Brackets(arm: 16).stroke(ThemeStyle.themeAccent, lineWidth: 2).padding(8).allowsHitTesting(false) }
            .overlay(alignment: .topLeading) { label.padding(16) }
            .overlay { if loading { ProgressView().controlSize(.small) } }
            .overlay {
                // Light from the screen's edge, for a face in a dark room.
                if mirror.fillLight {
                    frame.strokeBorder(mirror.warmth.light, lineWidth: 6)
                        .shadow(color: reduceTransparency ? .clear : mirror.warmth.light.opacity(0.8), radius: 16)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Miroir de la caméra\(mirror.cameraName.map { ", \($0)" } ?? "")")
    }

    /// The camera's name, in the mono face, with a dot that says it's live.
    private var label: some View {
        HStack(spacing: 5) {
            Circle().fill(loading ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(ThemeStyle.themeAccent)).frame(width: 6, height: 6)
            Text((mirror.cameraName ?? "Caméra").uppercased())
                .themeFont(.mono, size: 9.5)
                .tracking(0.8)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: 20)
        .foregroundStyle(.white.opacity(0.92))
        .background(Capsule().fill(.black.opacity(0.45)))
    }

    /// The framing lines over the picture.
    private var guides: some View {
        Canvas { context, size in
            var lines = Path()
            if mirror.guides.contains(.thirds) {
                for third in [1.0 / 3, 2.0 / 3] {
                    lines.move(to: CGPoint(x: size.width * third, y: 0))
                    lines.addLine(to: CGPoint(x: size.width * third, y: size.height))
                    lines.move(to: CGPoint(x: 0, y: size.height * third))
                    lines.addLine(to: CGPoint(x: size.width, y: size.height * third))
                }
            }
            if mirror.guides.contains(.center) {
                lines.move(to: CGPoint(x: size.width / 2, y: size.height * 0.08))
                lines.addLine(to: CGPoint(x: size.width / 2, y: size.height * 0.92))
            }
            if mirror.guides.contains(.eyes) {
                // Where the eyes sit in a well framed face: a little above the middle.
                lines.move(to: CGPoint(x: size.width * 0.2, y: size.height * 0.4))
                lines.addLine(to: CGPoint(x: size.width * 0.8, y: size.height * 0.4))
            }
            context.stroke(lines, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 0.8, dash: [4, 4]))
        }
        .accessibilityHidden(true)
    }

    // MARK: Controls

    private func controls(labels: Bool) -> some View {
        HStack(spacing: 6) {
            toggle(labels ? "Miroir" : nil, symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                   on: mirror.mirrored, help: "Retourner l'image : comme dans un miroir, ou comme les autres te voient") {
                mirror.mirrored.toggle()
            }
            zoomPicker
            guidesMenu(labels: labels)
            toggle(labels ? "Éclairage" : nil, symbol: "lightbulb.fill", on: mirror.fillLight,
                   help: "Allume le bord de l'écran pour éclairer ton visage") {
                mirror.fillLight.toggle()
            }
            Spacer(minLength: 0)
            cameraMenu(labels: labels)
        }
    }

    private func chip(_ title: String?, symbol: String, on: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
            if let title { Text(title).themeFont(.body, size: 11, weight: .semibold) }
        }
        .fixedSize()
        .padding(.horizontal, title == nil ? 8 : 10)
        .frame(height: 26)
        .foregroundStyle(on ? ThemeStyle.themeOnAccent : .themeInk.opacity(0.8))
        .background(Capsule().fill(on ? AnyShapeStyle(ThemeStyle.themeAccent) : AnyShapeStyle(.themeInk.opacity(0.08))))
        .contentShape(Capsule())
    }

    private func toggle(_ title: String?, symbol: String, on: Bool, help: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) { chip(title, symbol: symbol, on: on) }
            .buttonStyle(PlayerPressStyle(diameter: 0))
            .help(help)
            .accessibilityLabel(title ?? help)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var zoomPicker: some View {
        HStack(spacing: 1) {
            ForEach(MirrorFeature.zooms, id: \.self) { zoom in
                let on = mirror.zoom == zoom
                Button { mirror.zoom = zoom } label: {
                    Text(zoom == 1 ? "1×" : zoom == 1.5 ? "1,5×" : "2×")
                        .themeFont(.mono, size: 10.5)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .foregroundStyle(on ? ThemeStyle.themeOnAccent : .themeInk.opacity(0.75))
                        .background { if on { Capsule().fill(ThemeStyle.themeAccent) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(PlayerPressStyle(diameter: 0))
                .accessibilityLabel("Zoom \(zoom == 1 ? "1" : zoom == 1.5 ? "1,5" : "2")")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(.themeInk.opacity(0.08)))
    }

    private func guidesMenu(labels: Bool) -> some View {
        Menu {
            ForEach(MirrorFeature.Guide.allCases, id: \.self) { guide in
                Toggle(isOn: Binding(get: { mirror.guides.contains(guide) }, set: { _ in mirror.toggle(guide) })) {
                    Text(guide.title)
                }
            }
        } label: {
            chip(labels ? "Repères" : nil, symbol: "squareshape.split.3x3", on: !mirror.guides.isEmpty)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Des lignes pour cadrer ton visage")
    }

    private func cameraMenu(labels: Bool) -> some View {
        Menu {
            Section("Caméra") {
                Button { mirror.cameraID = nil } label: {
                    Text(mirror.cameraID == nil ? "✓ Par défaut" : "Par défaut")
                }
                ForEach(mirror.cameras) { camera in
                    Button { mirror.cameraID = camera.id } label: {
                        Text(mirror.cameraID == camera.id ? "✓ \(camera.name)" : camera.name)
                    }
                }
            }
            Divider()
            Button("Relancer la caméra", action: mirror.restart)
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.obsbot.OBSBOT_Center") {
                Button("Ouvrir OBSBOT Center") {
                    NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
                }
            }
        } label: {
            chip(labels ? "Caméra" : nil, symbol: "web.camera", on: false)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choisir la caméra, ou la relancer si l'image ne vient pas")
    }
}

extension MirrorFeature.Warmth {
    /// The light on the screen's edge: white, cooled or warmed, the same in every theme.
    var light: Color {
        switch self {
        case .cool: Color(red: 0.85, green: 0.92, blue: 1)
        case .neutral: Color(red: 1, green: 0.96, blue: 0.9)
        case .warm: Color(red: 1, green: 0.86, blue: 0.71)
        }
    }
}

/// Corner brackets `arm` long at the frame's corners, like a viewfinder's.
private struct Brackets: Shape {
    let arm: CGFloat

    func path(in rect: CGRect) -> Path {
        let corners: [(x: CGFloat, y: CGFloat, across: CGFloat, down: CGFloat)] = [
            (rect.minX, rect.minY, 1, 1), (rect.maxX, rect.minY, -1, 1), (rect.minX, rect.maxY, 1, -1),
            (rect.maxX, rect.maxY, -1, -1),
        ]
        return Path { path in
            for corner in corners {
                path.move(to: CGPoint(x: corner.x + corner.across * arm, y: corner.y))
                path.addLine(to: CGPoint(x: corner.x, y: corner.y))
                path.addLine(to: CGPoint(x: corner.x, y: corner.y + corner.down * arm))
            }
        }
    }
}

/// The capture session's live picture, filling its frame.
private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer = preview
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
