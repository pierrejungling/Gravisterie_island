// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// Everything that can play, under the player: a row each with play or pause, mute, and a small
/// volume. A click on a row hands it the big player. Mute and volume are the Sound tab's own.
struct SessionList: View {
    let media: MediaFeature

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var rows

    private static let rowHeight: CGFloat = 40
    /// More than this and the list scrolls, so the player keeps its room.
    private static let visibleRows = 3

    var body: some View {
        let sessions = media.sessions.sorted(by: MediaSession.chipOrder)
        let shown = min(sessions.count, Self.visibleRows)
        VStack(spacing: 4) {
            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    ForEach(sessions) { row($0) }
                }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: CGFloat(shown) * (Self.rowHeight + 2) - 2)
            if media.appSound?.needsPermission() == true {
                SessionNotice(
                    text: "Pour couper le son d'une app : Réglages Système › Confidentialité et sécurité › "
                        + "Enregistrement de l'écran et de l'audio système.")
            }
        }
    }

    private func row(_ session: MediaSession) -> some View {
        let chosen = media.isShown(session)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.9)) {
                    media.selectedSessionID = session.id
                }
            } label: {
                HStack(spacing: 9) {
                    icon(session)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(session.title)
                            .themeFont(.body, size: 11.5, weight: chosen ? .semibold : .medium)
                            .lineLimit(1)
                        Text(session.artist.isEmpty ? session.name : "\(session.name) · \(session.artist)")
                            .themeFont(.body, size: 10)
                            .foregroundStyle(.themeSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "waveform")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.themeAccent)
                        .opacity(session.playing ? 1 : 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPress())
            .help("Afficher \(session.name) dans le lecteur")
            .accessibilityLabel("\(session.name), \(session.title)")
            .accessibilityAddTraits(chosen ? .isSelected : [])

            control(session.playing ? "pause.fill" : "play.fill", session.playing ? "Pause" : "Lecture") {
                media.playPause(session)
            }
            if let sound = media.appSound {
                let muted = sound.isMuted(session.app)
                control(
                    muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    muted ? "Remettre le son de \(session.name)" : "Couper le son de \(session.name)",
                    lit: muted
                ) {
                    sound.toggleMute(session.app)
                }
                MiniVolume(level: muted ? 0 : sound.level(session.app), name: session.name) { level in
                    if muted, level > 0 { sound.toggleMute(session.app) }
                    sound.setLevel(level, session.app)
                }
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(height: Self.rowHeight)
        .foregroundStyle(.themeInk.opacity(chosen ? 1 : 0.78))
        .background {
            if chosen {
                shape.fill(.themeInk.opacity(theme.appearance == .light ? 0.08 : 0.11))
                    .overlay { shape.strokeBorder(.themeInk.opacity(0.09), lineWidth: 1) }
                    .matchedGeometryEffect(id: "chosen", in: rows)
            } else {
                shape.fill(.themeInk.opacity(0.035))
            }
        }
    }

    private func icon(_ session: MediaSession) -> some View {
        Group {
            if let url = session.appURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            } else {
                Image(systemName: "music.note")
            }
        }
        .frame(width: 22, height: 22)
    }

    private func control(_ symbol: String, _ label: String, lit: Bool = false, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(lit ? ThemeStyle.themeAccent : .themeInk)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A short volume track: click or drag along it.
private struct MiniVolume: View {
    let level: Double
    let name: String
    let set: (Double) -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.themeInk.opacity(0.18)).frame(height: 4)
                Capsule().fill(theme.color(.accent))
                    .frame(width: max(4, proxy.size.width * min(max(level, 0), 1)), height: 4)
                    .opacity(level > 0 ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    set(min(max(drag.location.x / max(proxy.size.width, 1), 0), 1))
                })
        }
        .frame(width: 82, height: 22)
        .help("Volume de \(name) : \(Int((level * 100).rounded())) %")
        .accessibilityElement()
        .accessibilityLabel("Volume de \(name)")
        .accessibilityValue("\(Int((level * 100).rounded())) %")
        .accessibilityAdjustableAction { set(min(max(level + ($0 == .increment ? 0.1 : -0.1), 0), 1)) }
    }
}

private struct RowPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.13), value: configuration.isPressed)
    }
}

/// Why something didn't happen, in a line or two.
struct SessionNotice: View {
    let text: String

    var body: some View {
        Text(text)
            .themeFont(.body, size: 10.5, weight: .medium)
            .foregroundStyle(.themeSecondary)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
    }
}
