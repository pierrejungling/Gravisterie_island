// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI
import Testing

@testable import NotchFeatures

/// The mirror's settings, and the tab drawn per theme. (SystemTests has the camera's lifecycle.)
@MainActor
struct MirrorSettingsTests {
    private func freshDefaults() -> UserDefaults { UserDefaults(suiteName: "Mirror-\(UUID())")! }

    @Test func everySettingIsRemembered() {
        let defaults = freshDefaults()
        let mirror = MirrorFeature(defaults: defaults)
        #expect(mirror.warmth == .warm && mirror.guides == [.center, .eyes])
        #expect(mirror.mirrored && !mirror.fillLight && mirror.zoom == 1)
        mirror.warmth = mirror.warmth.next
        mirror.toggle(.center)
        mirror.toggle(.thirds)
        mirror.mirrored = false
        mirror.fillLight = true
        mirror.zoom = 1.5
        let again = MirrorFeature(defaults: defaults)
        #expect(again.warmth == .cool && again.guides == [.eyes, .thirds])
        #expect(!again.mirrored && again.fillLight && again.zoom == 1.5)
    }

    /// The mirror, with a gradient standing in for the camera, at the default tab size, the smallest and
    /// the largest, light off and on, in `AUDIT_THEME` (Black without it). With SNAPSHOT_DIR set, the PNGs
    /// go there as mirror, mirror-light, each with -smallest and -max.
    @Test func drawsTheMirror() throws {
        let theme = Themes.theme(ProcessInfo.processInfo.environment["AUDIT_THEME"] ?? "black")
        let mirror = MirrorFeature(defaults: freshDefaults())
        let sizes = [
            ("", CGSize(width: 390, height: 190)), ("-smallest", CGSize(width: 350, height: 102)),
            ("-max", CGSize(width: 688, height: 400)),
        ]
        let dusk = [Color(red: 0.24, green: 0.21, blue: 0.32), Color(red: 0.77, green: 0.55, blue: 0.42)]
        for light in [false, true] {
            mirror.fillLight = light
            for (suffix, size) in sizes {
                let stage = MirrorStage(mirror: mirror) {
                    LinearGradient(colors: dusk, startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                try render(stage, name: "mirror\(light ? "-light" : "")\(suffix)", size: size, theme: theme)
            }
        }
    }

    /// The tab as FeatureSnapshotTests draws one: in the content area, on the theme's sheet.
    private func inNotch(_ view: some View, size: CGSize, theme: Theme) -> some View {
        view
            .frame(width: size.width, height: size.height)
            .padding(16)
            .background(theme.surface.color.color)
            .foregroundStyle(.themeInk)
            .environment(\.colorScheme, theme.appearance.colorScheme)
            .environment(\.theme, theme)
    }

    private func render(_ view: some View, name: String, size: CGSize, theme: Theme) throws {
        let host = NSHostingView(rootView: inNotch(view, size: size, theme: theme))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: size.width + 32, height: size.height + 32),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0)
        if let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: URL(filePath: directory).appending(path: "\(name).png"))
        }
    }
}
