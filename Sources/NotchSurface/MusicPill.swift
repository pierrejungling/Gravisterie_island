// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import SwiftUI

/// What's playing, as Apple's Dynamic Island shows it: the cover at one end and moving bars in the
/// cover's color at the other, with no title. The motion is drawn, not heard; paused, the bars rest.
struct MusicPill: View {
    let activity: Activity

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tint = Color.white.opacity(0.75)

    private var playing: Bool { activity.symbol != "pause.fill" }

    var body: some View {
        HStack(spacing: 0) {
            cover
            Spacer(minLength: 0)
            bars
        }
        .padding(.leading, 5)
        .padding(.trailing, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity.title)
        .task(id: activity.artwork) {
            tint = activity.artwork.flatMap(Self.color(of:)) ?? .white.opacity(0.75)
        }
    }

    @ViewBuilder private var cover: some View {
        if let image = activity.artwork.flatMap(NSImage.init(data:)) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 18, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            Image(systemName: "music.note")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
        }
    }

    private var bars: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !playing || reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                for index in 0..<6 {
                    let i = Double(index)
                    // Taller in the middle, each bar on its own two waves.
                    let reach = [0.5, 0.8, 1.0, 0.9, 0.7, 0.45][index]
                    let wave = 0.55 + 0.3 * sin(time * (5.3 + i * 0.9) + i * 1.7) + 0.15 * sin(time * 9.1 + i * 2.9)
                    let height = playing ? max(2.5, size.height * reach * wave) : 2.5
                    let bar = CGRect(x: Double(index) * 4, y: (size.height - height) / 2, width: 2.2, height: height)
                    context.fill(Path(roundedRect: bar, cornerRadius: 1.1), with: .color(tint))
                }
            }
        }
        .frame(width: 22.2, height: 15)
    }

    /// The cover's average color, brightened so it reads on black.
    private static func color(of data: Data) -> Color? {
        guard let image = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard
            let context = CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let base = NSColor(
            srgbRed: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255, alpha: 1)
        var (hue, saturation, brightness, alpha) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return Color(hue: hue, saturation: min(saturation * 1.1, 1), brightness: max(brightness, 0.78))
    }
}
