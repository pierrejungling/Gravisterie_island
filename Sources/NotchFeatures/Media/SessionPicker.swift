// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// One chip per thing that can play, above the player. Picking one hands it the whole player: cover,
/// progress, and the big buttons.
struct SessionPicker: View {
    let media: MediaFeature

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var chips

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(media.sessions.sorted { ($0.name, $0.id) < ($1.name, $1.id) }) { session in
                    chip(session)
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(height: 30)
    }

    private func chip(_ session: MediaSession) -> some View {
        let chosen = media.isShown(session)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            // Picking the system's own goes back to following it.
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.9)) {
                media.selectedSessionID = session.active ? nil : session.id
            }
        } label: {
            HStack(spacing: 6) {
                if let url = session.appURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .frame(width: 16, height: 16)
                }
                Text(session.title)
                    .themeFont(.body, size: 11, weight: chosen ? .semibold : .medium)
                    .lineLimit(1)
                    .frame(maxWidth: 150, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "waveform")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.themeAccent)
                    .opacity(session.playing ? 1 : 0)
            }
            .padding(.leading, 7)
            .padding(.trailing, 8)
            .frame(height: 26)
            .foregroundStyle(.themeInk.opacity(chosen ? 1 : 0.65))
            .background {
                if chosen {
                    shape.fill(.themeInk.opacity(theme.appearance == .light ? 0.09 : 0.13))
                        .overlay { shape.strokeBorder(.themeInk.opacity(0.1), lineWidth: 1) }
                        .matchedGeometryEffect(id: "chosen", in: chips)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(ChipPress())
        .help("\(session.name) : \(session.title)")
        .accessibilityLabel("\(session.name), \(session.title)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private struct ChipPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.13), value: configuration.isPressed)
    }
}

/// Why a command didn't happen, in a line or two under the player.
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
