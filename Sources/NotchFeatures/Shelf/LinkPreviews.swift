// SPDX-License-Identifier: MIT
import AppKit
import CryptoKit
import ImageIO
import NotchCore
import Observation
import SwiftUI

/// A site's picture and icon, to recognise a link at a glance.
///
/// Previews ask the web for pages, so what is asked is limited: public web sites only, with no
/// cookies. A copied link is fetched as it is only when it looks like an ordinary page; one with a
/// query, a fragment, or a long code in its path could be a one-time link (a password reset, an
/// invitation), so only its site's home page is asked for. Previews are kept on this Mac, and
/// `defaults write be.gravisterie.island links.previews -bool false` turns them off.
@MainActor
@Observable
public final class LinkPreviews {
    public struct Preview {
        public var picture: NSImage?
        public var icon: NSImage?
    }

    public static let shared = LinkPreviews()

    private var found: [String: Preview] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private let folder = AppSupport.file("apercus-liens")

    /// What's known of `address`, asking for it the first time. `saved` marks a link the user keeps
    /// on the shelf, whose own page is fine to ask for.
    func preview(of address: String, saved: Bool = false) -> Preview? {
        guard UserDefaults.standard.object(forKey: "links.previews") as? Bool ?? true,
            let page = Self.pageToAsk(for: address, saved: saved)
        else { return nil }
        let key = Self.key(page.absoluteString)
        if let preview = found[key] { return preview }
        if asked.insert(key).inserted {
            Task { await load(page, key: key) }
        }
        return nil
    }

    /// The address a preview may be asked from: the link itself, only its site's home page when it
    /// might carry a secret, or nothing for anything that isn't a public web site.
    nonisolated static func pageToAsk(for address: String, saved: Bool) -> URL? {
        guard var parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
            ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.user == nil, parts.password == nil,
            let host = parts.host?.lowercased(), isPublic(host)
        else { return nil }
        parts.scheme = "https"
        // Tracking tags say nothing about the page, so they're left behind.
        if let items = parts.queryItems {
            let kept = items.filter { item in
                !item.name.hasPrefix("utm_") && !["fbclid", "gclid", "igsh", "igshid", "si", "feature"].contains(item.name)
            }
            parts.queryItems = kept.isEmpty ? nil : kept
        }
        // A YouTube video's address is public, and the video is what tells it apart.
        let video =
            ["youtube.com", "www.youtube.com", "m.youtube.com"].contains(host) && parts.path == "/watch"
            || host == "youtu.be"
        let secretive =
            parts.query != nil || parts.fragment != nil
            || parts.path.split(separator: "/").contains { segment in
                segment.count >= 20 && segment.contains(where: \.isNumber)
                    && !segment.contains("-")
            }
        if secretive, !saved, !video {
            parts.path = "/"
            parts.query = nil
            parts.fragment = nil
        }
        return parts.url
    }

    /// A name on the public web: not this Mac, not a device on the local network, not a bare number.
    nonisolated static func isPublic(_ host: String) -> Bool {
        guard host.contains("."), !host.contains(":"), !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
            !host.hasSuffix(".internal"), !host.hasSuffix(".lan"), !host.hasSuffix(".home")
        else { return false }
        return !host.allSatisfy { $0.isNumber || $0 == "." }
    }

    /// The preview picture and the icon a page names, resolved against its address.
    nonisolated static func images(in html: String, page: URL) -> (picture: URL?, icon: URL?) {
        func attributes(_ tag: Substring) -> [String: String] {
            var result: [String: String] = [:]
            for match in tag.matches(of: /([A-Za-z:_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/) {
                result[match.1.lowercased()] = String(match.2 ?? match.3 ?? "").replacingOccurrences(of: "&amp;", with: "&")
            }
            return result
        }
        func resolve(_ text: String?) -> URL? {
            guard let text, !text.isEmpty, let url = URL(string: text, relativeTo: page)?.absoluteURL,
                url.scheme == "https", let host = url.host()?.lowercased(), isPublic(host)
            else { return nil }
            return url
        }
        var picture: URL?
        var icon: URL?
        var touchIcon: URL?
        for match in html.matches(of: /<(meta|link)\b[^>]*>/.ignoresCase()) {
            let tag = attributes(match.0)
            let property = (tag["property"] ?? tag["name"] ?? "").lowercased()
            if picture == nil, property == "og:image" || property == "twitter:image" {
                picture = resolve(tag["content"])
            }
            let relation = (tag["rel"] ?? "").lowercased()
            if relation.contains("apple-touch-icon") {
                touchIcon = touchIcon ?? resolve(tag["href"])
            } else if relation.split(separator: " ").contains("icon") {
                icon = icon ?? resolve(tag["href"])
            }
        }
        return (picture, touchIcon ?? icon ?? resolve("/favicon.ico"))
    }

    private func load(_ page: URL, key: String) async {
        let pictureFile = folder.appending(path: "\(key)-image.png")
        let iconFile = folder.appending(path: "\(key)-icon.png")
        var preview = Preview(picture: NSImage(contentsOf: pictureFile), icon: NSImage(contentsOf: iconFile))
        if preview.picture == nil, preview.icon == nil {
            let session = URLSession(configuration: .ephemeral)  // no cookies, nothing kept
            defer { session.finishTasksAndInvalidate() }
            let html = await Self.get(page, with: session, limit: 1_500_000).map { String(decoding: $0, as: UTF8.self) }
            let named = Self.images(in: html ?? "", page: page)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (url, file, side) in [(named.picture, pictureFile, 640), (named.icon, iconFile, 96)] {
                guard let url, let data = await Self.get(url, with: session, limit: 6_000_000),
                    let png = Self.shrink(data, to: side)
                else { continue }
                try? png.write(to: file, options: .atomic)
            }
            // A page that names no icon still belongs to a site that has one.
            if !FileManager.default.fileExists(atPath: iconFile.path),
                let home = URL(string: "/", relativeTo: page)?.absoluteURL, home != page,
                let data = await Self.get(home, with: session, limit: 1_500_000),
                let url = Self.images(in: String(decoding: data, as: UTF8.self), page: home).icon,
                let image = await Self.get(url, with: session, limit: 6_000_000), let png = Self.shrink(image, to: 96)
            {
                try? png.write(to: iconFile, options: .atomic)
            }
            preview = Preview(picture: NSImage(contentsOf: pictureFile), icon: NSImage(contentsOf: iconFile))
        }
        // The picture fades in where the card had only text, instead of popping.
        withAnimation(.easeOut(duration: 0.2)) { found[key] = preview }
    }

    nonisolated private static func get(_ url: URL, with session: URLSession, limit: Int) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        // Sites hand their preview tags to link previewers.
        request.setValue("Mozilla/5.0 (Macintosh) LinkPreview facebookexternalhit/1.1", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200, data.count <= limit
        else { return nil }
        return data
    }

    nonisolated private static func shrink(_ data: Data, to side: Int) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
            // An .ico holds several sizes: the last is usually the largest.
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, CGImageSourceGetCount(source) - 1, options as CFDictionary)
        else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    nonisolated private static func key(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
