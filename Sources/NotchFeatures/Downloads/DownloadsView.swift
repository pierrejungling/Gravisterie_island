// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI
import UniformTypeIdentifiers

/// The Downloads tab: what's arriving on top, with its ring, speed and time left; then the latest
/// files, to open, drag out, or find in Finder.
struct DownloadsView: View {
    let downloads: DownloadsFeature

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if downloads.downloads.isEmpty && downloads.recent.isEmpty {
                empty
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(downloads.downloads) { ArrivingRow(download: $0) }
                        if !downloads.downloads.isEmpty && !downloads.recent.isEmpty {
                            Rectangle().fill(.themeInk.opacity(0.1)).frame(height: 1).padding(.vertical, 4)
                        }
                        ForEach(downloads.recent) { item in
                            FileRow(item: item, open: { downloads.open(item) }, reveal: { downloads.reveal(item.url) })
                        }
                    }
                    .animation(
                        reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.25),
                        value: downloads.downloads.map(\.id))
                }
                .scrollIndicators(.never)
                .fadingEdges()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("TÉLÉCHARGEMENTS")
                .themeFont(.mono, size: 10)
                .tracking(1)
                .foregroundStyle(.themeInk.opacity(0.55))
            if !downloads.downloads.isEmpty {
                Text("\(downloads.downloads.count) en cours")
                    .themeFont(.mono, size: 10)
                    .foregroundStyle(DownloadRing.blue)
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
            Button(action: downloads.openFolder) {
                HStack(spacing: 5) {
                    Image(systemName: "folder").font(.system(size: 10.5, weight: .semibold))
                    Text("Ouvrir le dossier").themeFont(.body, size: 11, weight: .semibold)
                }
                .padding(.horizontal, 10)
                .frame(height: 24)
                .foregroundStyle(.themeInk.opacity(0.85))
                .background(Capsule().fill(.themeInk.opacity(0.08)))
                .contentShape(Capsule())
            }
            .buttonStyle(PlayerPressStyle(diameter: 0))
            .help("Ouvrir Téléchargements dans le Finder")
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            DownloadRing(level: 0, side: 30, line: 3)
            Text("Rien ne se télécharge").themeFont(.body, size: 13, weight: .semibold)
            Text("Ce qui arrive dans Téléchargements s'affiche ici et dans l'île.")
                .themeFont(.body, size: 11.5)
                .foregroundStyle(.themeInk.opacity(0.6))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A file still arriving: its ring, its name, how much has come and how fast, and a thin bar.
private struct ArrivingRow: View {
    let download: DownloadsFeature.Download

    var body: some View {
        HStack(spacing: 10) {
            DownloadRing(level: download.fraction ?? 0, side: 26, line: 3)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(download.name).themeFont(.body, size: 12.5, weight: .semibold).lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    do {
                        Text("\(Int(((download.fraction ?? 0) * 100).rounded(.down))) %")
                            .themeFont(.mono, size: 11)
                            .foregroundStyle(DownloadRing.blue)
                            .contentTransition(.numericText())
                    }
                }
                GeometryReader { proxy in
                    Capsule().fill(DownloadRing.blue.opacity(0.18))
                        .overlay(alignment: .leading) {
                            Capsule().fill(DownloadRing.blue)
                                .frame(width: proxy.size.width * (download.fraction ?? 0))
                                .animation(.linear(duration: 0.5), value: download.fraction)
                        }
                }
                .frame(height: 3)
                Text(words).themeFont(.mono, size: 10).foregroundStyle(.themeInk.opacity(0.55)).lineLimit(1)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DownloadRing.blue.opacity(0.08)))
        .accessibilityElement(children: .combine)
    }

    private var words: String {
        var parts = [DownloadsFeature.bytes(download.received)]
        if let total = download.total { parts[0] += " sur " + DownloadsFeature.bytes(total) }
        if download.rate > 1024 {
            parts.append("\(DownloadsFeature.bytes(Int64(download.rate)))/s")
            if let total = download.total, total > download.received {
                parts.append(DownloadsFeature.duration(Double(total - download.received) / download.rate))
            }
        }
        return parts.joined(separator: " · ")
    }
}

/// A file in the folder: its icon, name, size and when it came. Click to open, drag it out, or
/// right-click to find it.
private struct FileRow: View {
    let item: DownloadsFeature.Item
    let open: () -> Void
    let reveal: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.url.lastPathComponent).themeFont(.body, size: 12.5, weight: .medium).lineLimit(1)
                        .truncationMode(.middle)
                    Text(details).themeFont(.mono, size: 10).foregroundStyle(.themeInk.opacity(0.5)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if hovering {
                    Button(action: reveal) {
                        Image(systemName: "magnifyingglass").font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(.themeInk.opacity(0.1)))
                    }
                    .buttonStyle(PlayerPressStyle(diameter: 0))
                    .help("Afficher dans le Finder")
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.themeInk.opacity(hovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .contextMenu {
            Button("Ouvrir", action: open)
            Button("Afficher dans le Finder", action: reveal)
        }
        .help(item.url.lastPathComponent)
    }

    private var details: String {
        let when = item.added.formatted(.relative(presentation: .named))
        return "\(DownloadsFeature.bytes(item.size)) · \(when)"
    }
}
