// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import SwiftUI

/// What a coding agent is up to, said as quietly as it can be: while it works, its mark and three
/// small dots; when it needs the user, an amber "Action requise"; when it's done, "Terminé" with a
/// green tick. With nothing going on, there's no pill at all.
struct ClaudePill: View {
    let activity: Activity

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Mood { case working, waiting, done }

    static func mood(of activity: Activity) -> Mood {
        switch activity.symbol {
        case "hand.raised.fill": .waiting
        case "checkmark": .done
        default: .working
        }
    }

    /// Working takes as little room as it can; the others need their word.
    static func width(of activity: Activity) -> CGFloat {
        guard mood(of: activity) != .working, let word = activity.caption else { return 60 }
        let font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        return ((word as NSString).size(withAttributes: [.font: font]).width * 1.04).rounded(.up) + 58
    }

    static let clay = Color(red: 0.85, green: 0.47, blue: 0.34)
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.25)

    var body: some View {
        let mood = Self.mood(of: activity)
        HStack(spacing: 6) {
            ClaudeMark().fill(Self.clay).frame(width: 12, height: 12)
            switch mood {
            case .working:
                Spacer(minLength: 0)
                dots
            case .waiting:
                word(Self.amber)
                Spacer(minLength: 0)
                beacon
            case .done:
                word(.white)
                Spacer(minLength: 0)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white, PrinterPill.green)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 9)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: activity.symbol)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [
                "Claude", mood == .working ? "travaille" : activity.caption, activity.title,
            ].compactMap { $0 }.joined(separator: ", "))
    }

    private func word(_ color: Color) -> some View {
        Text(activity.caption ?? "")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .transition(.opacity)
    }

    /// A slow wave, quiet enough to sit at the edge of the eye.
    private var dots: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    Circle().fill(.white)
                        .frame(width: 3.5, height: 3.5)
                        .opacity(reduceMotion ? 0.6 : 0.3 + 0.5 * max(0, sin(time * 4 - Double(index) * 0.9)))
                }
            }
        }
    }

    /// An amber dot that breathes, so a question doesn't go unseen.
    private var beacon: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion)) { timeline in
            let phase = reduceMotion ? 1 : (sin(timeline.date.timeIntervalSinceReferenceDate * 3.2) + 1) / 2
            ZStack {
                Circle().fill(Self.amber.opacity(0.28 * phase)).frame(width: 13, height: 13)
                Circle().fill(Self.amber).frame(width: 6.5, height: 6.5)
            }
        }
        .frame(width: 13, height: 13)
    }
}

/// Claude's spark: rays from a center, drawn here. Claude and its mark belong to Anthropic, shown
/// only to say which agent this is.
struct ClaudeMark: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var rays = Path()
        // Uneven lengths, as a hand would draw them.
        for (index, reach) in [1.0, 0.82, 0.96, 0.78, 1.0, 0.86, 0.92, 0.8, 0.98, 0.84].enumerated() {
            let angle = Double(index) / 10 * 2 * .pi - .pi / 2
            rays.move(to: center)
            rays.addLine(
                to: CGPoint(x: center.x + cos(angle) * radius * reach, y: center.y + sin(angle) * radius * reach))
        }
        return rays.strokedPath(StrokeStyle(lineWidth: radius * 0.24, lineCap: .round))
    }
}
