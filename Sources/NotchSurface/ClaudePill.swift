// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import SwiftUI

/// What a coding agent is up to, said as quietly as it can be: while it works, its mark and how
/// long it has been at it; when it needs the user, an amber "Action requise"; when it's done, "Terminé" with a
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
        // Working: room for hours, so the pill doesn't change width as time passes.
        guard mood(of: activity) != .working, let word = activity.caption else { return 84 }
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
                elapsed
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

    /// The time on this turn, counting up. Digits of one width, so it ticks without moving; no
    /// other motion, to sit at the edge of the eye.
    @ViewBuilder var elapsed: some View {
        if let since = activity.since {
            Text(timerInterval: since...Date.distantFuture, countsDown: false)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// The island's whole status: the spark alone, alive while it works, amber and breathing when
    /// it needs you, green when it's done.
    @ViewBuilder var liveMark: some View {
        switch Self.mood(of: activity) {
        case .working: ClaudeSpinner().frame(width: 14, height: 14)
        case .waiting:
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion)) { timeline in
                let phase = reduceMotion ? 1 : (sin(timeline.date.timeIntervalSinceReferenceDate * 3.2) + 1) / 2
                ClaudeMark().fill(Self.amber).frame(width: 14, height: 14).opacity(0.55 + 0.45 * phase)
            }
        case .done: ClaudeMark().fill(PrinterPill.green).frame(width: 14, height: 14)
        }
    }

    /// An amber dot that breathes, so a question doesn't go unseen.
    var beacon: some View {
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

/// Claude's spark at work, as in the chat: the rays breathe, each on its own beat, while the whole
/// turns slowly. Still when motion is reduced.
struct ClaudeSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2
                var rays = Path()
                for index in 0..<10 {
                    let beat = 0.5 + 0.5 * sin(time * 3.4 + Double(index) * 1.3)
                    let reach = 0.55 + 0.45 * beat
                    let angle = Double(index) / 10 * 2 * .pi - .pi / 2 + time * 0.6
                    rays.move(to: center)
                    rays.addLine(to: CGPoint(x: center.x + cos(angle) * radius * reach, y: center.y + sin(angle) * radius * reach))
                }
                context.stroke(rays, with: .color(ClaudePill.clay), style: StrokeStyle(lineWidth: radius * 0.24, lineCap: .round))
            }
        }
    }
}
