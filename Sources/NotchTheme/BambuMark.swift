// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

/// Bambu Lab's mark, for the printer: two bars, each cut on a slant. The logo is Bambu Lab's
/// trademark, used here only to say which printer is being followed.
public struct BambuMark: Shape {
    /// The mark's own drawing, 8.33 by 10.84.
    static let size = CGSize(width: 8.331, height: 10.836)
    static let pieces: [[CGPoint]] = [
        [CGPoint(x: 8.331, y: 5.567), CGPoint(x: 8.331, y: 10.836), CGPoint(x: 4.465, y: 10.836), CGPoint(x: 4.465, y: 4.046)],
        [CGPoint(x: 3.866, y: 10.832), CGPoint(x: 0, y: 10.832), CGPoint(x: 0, y: 7.438), CGPoint(x: 3.866, y: 5.916)],
        [CGPoint(x: 3.866, y: 5.268), CGPoint(x: 0, y: 6.789), CGPoint(x: 0, y: 0), CGPoint(x: 3.866, y: 0)],
        [CGPoint(x: 8.331, y: 4.916), CGPoint(x: 4.465, y: 3.395), CGPoint(x: 4.465, y: 0), CGPoint(x: 8.331, y: 0)],
    ]

    public init() {}

    public func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / Self.size.width, rect.height / Self.size.height)
        let left = rect.midX - Self.size.width * scale / 2
        let top = rect.midY - Self.size.height * scale / 2
        return Path { path in
            for piece in Self.pieces {
                path.addLines(piece.map { CGPoint(x: left + $0.x * scale, y: top + $0.y * scale) })
                path.closeSubpath()
            }
        }
    }

    /// The mark in an icon's square, tinted by whoever draws it.
    static func icon(side: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            let inner = rect.insetBy(dx: 0, dy: rect.height * 0.055)
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(BambuMark().path(in: inner).cgPath)
            NSColor.black.setFill()
            context.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }
}
