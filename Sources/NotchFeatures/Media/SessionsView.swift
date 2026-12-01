// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// Everything that can play, one row each, as Control Center lists them.
struct SessionsView: View {
    let media: MediaFeature
    let showPlayer: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Lectures en cours")
                    .themeFont(.display, size: 13, weight: .bold)
                Spacer()
                Button("Lecteur complet", action: showPlayer)
                    .buttonStyle(.plain)
                    .themeFont(.body, size: 11, weight: .semibold)
                    .foregroundStyle(.themeSecondary)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(media.sessions) { session in
                        row(session)
                        if session.id != media.sessions.last?.id { Divider().opacity(0.5) }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func row(_ session: MediaSession) -> some View {
        HStack(spacing: 10) {
            Button {
                media.open(session)
            } label: {
                cover(session)
            }
            .buttonStyle(.plain)
            .help("Ouvrir \(session.name)")
            .accessibilityLabel("Ouvrir \(session.name)")
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title).themeFont(.body, size: 12.5, weight: .semibold).lineLimit(1)
                Text(session.artist.isEmpty ? session.name : session.artist)
                    .themeFont(.body, size: 11)
                    .foregroundStyle(.themeSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if session.control == .openOnly {
                button("arrow.up.forward.app", "Commander dans \(session.name)") { media.open(session) }
            } else {
                button(session.playing ? "pause.fill" : "play.fill", session.playing ? "Pause" : "Lecture") {
                    media.playPause(session)
                }
                if ScriptedPlayer(bundleID: session.app) != nil {
                    button("forward.fill", "Morceau suivant") { media.skip(session) }
                } else {
                    button("goforward.15", "Avancer de 15 secondes") { media.skip(session) }
                }
            }
        }
        .padding(.vertical, 7)
    }

    /// The cover with its app's icon on the corner.
    private func cover(_ session: MediaSession) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image = session.cover {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle().fill(.themeInk.opacity(0.12))
                        .overlay { Image(systemName: "music.note") }
                }
            }
            .frame(width: 42, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            if let url = session.appURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 18, height: 18)
                    .offset(x: 4, y: 4)
            }
        }
        .padding(.trailing, 4)
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.themeInk)
        .help(label)
        .accessibilityLabel(label)
    }
}
