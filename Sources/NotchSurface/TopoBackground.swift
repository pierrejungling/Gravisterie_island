// SPDX-License-Identifier: MIT
import NotchTheme
import SwiftUI

/// Moving contour lines, ported from La Gravisterie's `topo-fond.ts`: a 3D noise relief whose third
/// dimension is time, so the lines ripple in place instead of sliding. It redraws only while
/// `animated`; otherwise it holds one still frame and costs nothing.
public struct TopoBackground: View {
    let color: Color
    let cell: Double
    /// Zoom of the relief: smaller makes wider shapes.
    var scale = 0.0042
    var levels = 26
    var opacity = 0.15
    var animated = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(color: Color, cell: Double, opacity: Double = 0.15, animated: Bool = true) {
        self.color = color
        self.cell = cell
        self.opacity = opacity
        self.animated = animated
    }

    /// The app's speed, in noise units per second.
    private static let speed = 0.0175

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !animated || reduceMotion)) { timeline in
            Canvas { context, size in
                // Wrapped on the noise's own period (256 units), so it never jumps.
                let seconds = timeline.date.timeIntervalSinceReferenceDate
                let time = (seconds * Self.speed).truncatingRemainder(dividingBy: 160)
                let (thin, strong) = Topo.contours(
                    size: size, cell: cell, scale: scale, levels: levels, time: 3.7 + time)
                context.stroke(thin, with: .color(color.opacity(opacity)), lineWidth: 1)
                context.stroke(strong, with: .color(color.opacity(min(opacity * 1.7, 1))), lineWidth: 1.4)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private enum Topo {
    static let perm: [Int] = {
        var table = Array(0..<256)
        var seed: UInt64 = 20_260_911
        for i in stride(from: 255, to: 0, by: -1) {
            seed = (seed &* 1_664_525 &+ 1_013_904_223) & 0xFFFF_FFFF
            table.swapAt(i, Int(seed % UInt64(i + 1)))
        }
        return table + table
    }()

    static func fade(_ t: Double) -> Double { t * t * t * (t * (t * 6 - 15) + 10) }
    static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    static func gradient(_ hash: Int, _ x: Double, _ y: Double, _ z: Double) -> Double {
        let k = hash & 15
        let u = k < 8 ? x : y
        let v = k < 4 ? y : (k == 12 || k == 14 ? x : z)
        return (k & 1 == 0 ? u : -u) + (k & 2 == 0 ? v : -v)
    }

    static func noise(_ px: Double, _ py: Double, _ pz: Double) -> Double {
        let (xi, yi, zi) = (px.rounded(.down), py.rounded(.down), pz.rounded(.down))
        let (cx, cy, cz) = (Int(xi) & 255, Int(yi) & 255, Int(zi) & 255)
        let (x, y, z) = (px - xi, py - yi, pz - zi)
        let (u, v, w) = (fade(x), fade(y), fade(z))
        let a = perm[cx] + cy
        let (aa, ab) = (perm[a] + cz, perm[a + 1] + cz)
        let b = perm[cx + 1] + cy
        let (ba, bb) = (perm[b] + cz, perm[b + 1] + cz)
        let near = mix(
            mix(gradient(perm[aa], x, y, z), gradient(perm[ba], x - 1, y, z), u),
            mix(gradient(perm[ab], x, y - 1, z), gradient(perm[bb], x - 1, y - 1, z), u), v)
        let far = mix(
            mix(gradient(perm[aa + 1], x, y, z - 1), gradient(perm[ba + 1], x - 1, y, z - 1), u),
            mix(gradient(perm[ab + 1], x, y - 1, z - 1), gradient(perm[bb + 1], x - 1, y - 1, z - 1), u), v)
        return mix(near, far, w)
    }

    /// Marching squares over the relief: ordinary lines, and a master line every fifth level.
    static func contours(size: CGSize, cell: Double, scale: Double, levels: Int, time: Double) -> (Path, Path) {
        var thin = Path()
        var strong = Path()
        guard cell > 0, size.width > 0, size.height > 0 else { return (thin, strong) }
        let columns = Int((size.width / cell).rounded(.up)) + 1
        let rows = Int((size.height / cell).rounded(.up)) + 1
        var field = [Double](repeating: 0, count: columns * rows)
        for j in 0..<rows {
            for i in 0..<columns {
                let (x, y) = (Double(i) * cell * scale, Double(j) * cell * scale)
                let value = noise(x, y, time) + 0.45 * noise(x * 2.3 + 40, y * 2.3 + 17, time * 1.6 + 9)
                field[j * columns + i] = (value * 0.62 + 0.5) * Double(levels)
            }
        }
        for j in 0..<(rows - 1) {
            let (y0, y1) = (Double(j) * cell, Double(j + 1) * cell)
            for i in 0..<(columns - 1) {
                let a = field[j * columns + i]
                let b = field[j * columns + i + 1]
                let c = field[(j + 1) * columns + i + 1]
                let d = field[(j + 1) * columns + i]
                let low = min(a, b, c, d)
                let high = max(a, b, c, d)
                var level = low.rounded(.up)
                let (x0, x1) = (Double(i) * cell, Double(i + 1) * cell)
                while level <= high {
                    defer { level += 1 }
                    if level == low { continue }
                    let n = level
                    var points: [CGPoint] = []
                    if (a < n) != (b < n) { points.append(CGPoint(x: x0 + (n - a) / (b - a) * cell, y: y0)) }
                    if (b < n) != (c < n) { points.append(CGPoint(x: x1, y: y0 + (n - b) / (c - b) * cell)) }
                    if (d < n) != (c < n) { points.append(CGPoint(x: x0 + (n - d) / (c - d) * cell, y: y1)) }
                    if (a < n) != (d < n) { points.append(CGPoint(x: x0, y: y0 + (n - a) / (d - a) * cell)) }
                    var segments: [(Int, Int)] = []
                    if points.count == 2 {
                        segments = [(0, 1)]
                    } else if points.count == 4 {
                        // A saddle: joined by the height at the cell's center.
                        let centerAbove = (a + b + c + d) / 4 >= n
                        segments = (a >= n) == centerAbove ? [(0, 1), (2, 3)] : [(0, 3), (1, 2)]
                    }
                    let isStrong = Int(n) % 5 == 0
                    for (from, to) in segments {
                        if isStrong {
                            strong.move(to: points[from])
                            strong.addLine(to: points[to])
                        } else {
                            thin.move(to: points[from])
                            thin.addLine(to: points[to])
                        }
                    }
                }
            }
        }
        return (thin, strong)
    }
}
