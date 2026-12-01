// SPDX-License-Identifier: MIT
import AppKit
import ImageIO
import NotchTheme
import SwiftUI

/// Several files copied at once, as a little folder with the first ones peeking out of it. They fan
/// out under the pointer.
struct ClipFolder: View {
    let paths: [String]

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        let shown = Array(paths.prefix(3))
        let open = hovered && !reduceMotion
        ZStack(alignment: .bottom) {
            // The back, with its tab.
            FolderBack().fill(theme.color(.accent).opacity(0.38))
                .frame(width: 92, height: 62)
            ForEach(Array(shown.enumerated().reversed()), id: \.offset) { index, path in
                let spread = Double(index) - Double(shown.count - 1) / 2
                FilePreview(path: path, side: 38)
                    .padding(3)
                    .background(.white, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .rotationEffect(.degrees(spread * (open ? 13 : 7)))
                    .offset(x: spread * (open ? 26 : 15), y: open ? -27 : -19)
            }
            // The front pocket hides the lower part of the files.
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(theme.color(.accent).opacity(0.86))
                .frame(width: 92, height: 38)
                .overlay {
                    Text("\(paths.count)")
                        .themeFont(.mono, size: 13, weight: .bold)
                        .foregroundStyle(.white)
                }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 84, alignment: .bottom)
        .animation(.spring(duration: 0.3, bounce: 0.25), value: open)
        .onHover { hovered = $0 }
        .accessibilityElement()
        .accessibilityLabel("Dossier de \(paths.count) fichiers")
    }
}

private struct FolderBack: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: CGRect(x: 0, y: 8, width: rect.width, height: rect.height - 8), cornerRadius: 7)
        path.addPath(Path(roundedRect: CGRect(x: 0, y: 0, width: rect.width * 0.45, height: 18), cornerRadius: 6))
        return path
    }
}

/// A file's picture when it's an image, else its Finder icon.
struct FilePreview: View {
    let path: String
    let side: CGFloat

    var body: some View {
        Group {
            if let image = Self.thumbnail(path) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
                    .frame(width: side, height: side)
            }
        }
    }

    @MainActor private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 80
        return cache
    }()

    /// A small copy of an image file, made once; nil for anything else.
    @MainActor static func thumbnail(_ path: String, pixels: Int = 600) -> NSImage? {
        let key = "\(pixels)/\(path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        // ImageIO can't draw SVG; AppKit can.
        if path.lowercased().hasSuffix(".svg") {
            guard let drawing = NSImage(contentsOfFile: path), drawing.size.width > 0 else { return nil }
            cache.setObject(drawing, forKey: key)
            return drawing
        }
        guard let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil),
            CGImageSourceGetCount(source) > 0,
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let thumbnail = NSImage(cgImage: image, size: .zero)
        cache.setObject(thumbnail, forKey: key)
        return thumbnail
    }
}
