// SPDX-License-Identifier: MIT
import SwiftUI

/// The notch outline. Flush with the top edge it flares outward at the top corners, like the
/// physical cutout, and rounds its bottom corners; floating (notchless displays) it's a rounded
/// pill. Both radii animate, so compact and expanded read as one object changing shape.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var flushTop = true
    /// A floating shape in two pieces with this gap left between them, for the island's ring: where
    /// it starts and ends from the shape's left edge. Both zero for one piece.
    var gapStart: CGFloat = 0
    var gapEnd: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard flushTop else {
            let radius = min(bottomRadius, rect.height / 2)
            guard gapEnd > gapStart else { return Path(roundedRect: rect, cornerRadius: radius, style: .continuous) }
            var path = Path()
            let left = CGRect(x: rect.minX, y: rect.minY, width: max(gapStart, 0), height: rect.height)
            let right = CGRect(x: rect.minX + gapEnd, y: rect.minY, width: max(rect.width - gapEnd, 0), height: rect.height)
            for piece in [left, right] where piece.width > 1 {
                path.addRoundedRect(
                    in: piece, cornerSize: CGSize(width: min(radius, piece.width / 2), height: radius), style: .continuous)
            }
            return path
        }
        let top = max(0, min(topRadius, rect.width / 4, rect.height / 2))
        let bottom = max(0, min(bottomRadius, (rect.width - top * 2) / 2, rect.height - top))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + top, y: rect.minY + top), control: CGPoint(x: rect.minX + top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + top + bottom, y: rect.maxY), control: CGPoint(x: rect.minX + top, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom), control: CGPoint(x: rect.maxX - top, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - top, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
