// SPDX-License-Identifier: MIT
import NotchTheme
import SwiftUI

/// The timer tab. A countdown shows as a dial: a ring that drains as it runs, with when it rings,
/// the time left, and its length inside, and the presets around it like the hours on a clock face,
/// the running one marked. Beside the dial sit the switch between Timer, Stopwatch, and Keep Awake,
/// the countdown's controls, and a field for any other length. The stopwatch and keep awake show
/// their time where the dial is and their controls beside it. A shorter notch draws the ring alone
/// and moves the presets beside it.
struct TimerView: View {
    let timer: TimerFeature

    var body: some View {
        GeometryReader { TimerLayout(timer: timer, size: $0.size) }
    }

    // Words other tabs and the tests share.
    static func length(_ seconds: TimeInterval, short: Bool = false) -> String { TimerLayout.length(seconds, short: short) }
    static func spoken(_ seconds: TimeInterval) -> String { TimerLayout.spoken(seconds) }
    static func clock(_ date: Date) -> String { TimerLayout.clock(date) }
    static func seconds(fromMinutes text: String) -> TimeInterval? { TimerLayout.seconds(fromMinutes: text) }
}

/// The tab at the size it has. From 600 by 330 pt it is roomy: the dial, the wheels, the controls
/// and the clocks all grow to fill what the larger notch gives, instead of sitting in a corner.
private struct TimerLayout: View {
    let timer: TimerFeature
    let size: CGSize
    private var roomy: Bool { size.height >= 330 && size.width >= 600 }

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// The wheels' hours, minutes and seconds, which open on the last length started.
    @State private var hours: Int
    @State private var minutes: Int
    @State private var seconds: Int
    /// The alarm being set: its time, and the days it repeats on.
    @State private var alarmHour = 7
    @State private var alarmMinute = 0
    @State private var alarmDays: Set<Int> = []

    init(timer: TimerFeature, size: CGSize) {
        self.timer = timer
        self.size = size
        let last = Int(timer.lastDuration)
        _hours = State(initialValue: min(last / 3600, 23))
        _minutes = State(initialValue: last / 60 % 60)
        _seconds = State(initialValue: last % 60)
        let soon = Calendar.current.dateComponents([.hour, .minute], from: .now.addingTimeInterval(3600))
        _alarmHour = State(initialValue: soon.hour ?? 7)
        _alarmMinute = State(initialValue: 0)
    }

    var body: some View {
        GeometryReader { proxy in
            let dial = Dial(fitting: proxy.size, reach: ringStyle.reach, cap: roomy ? 2.2 : 1.25)
            HStack(alignment: .top, spacing: Dial.gap) {
                Group {
                    switch timer.mode {
                    case .countdown: countdownDial(dial)
                    case .stopwatch: stopwatchClock(large: dial.ringed)
                    case .alarm: alarmClock(large: dial.ringed)
                    case .keepAwake: awakeClock(large: dial.ringed)
                    }
                }
                .frame(width: dial.width, height: proxy.size.height)
                VStack(alignment: .leading, spacing: dial.ringed ? 12 : 6) {
                    modeSwitch
                    Group {
                        switch timer.mode {
                        case .countdown:
                            if dial.ringed { countdownColumn } else { compactCountdownColumn }
                        case .stopwatch: stopwatchColumn
                        case .alarm: alarmColumn
                        case .keepAwake: awakeColumn
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .background { undoSwapKey }
    }

    private var ringStyle: RingStyle { RingStyle(theme) }

    /// Whether the accent glows: on a dark sheet, without Reduce Transparency.
    private var glows: Bool { theme.appearance == .dark && !reduceTransparency }

    /// The accent's glow at `strength`, or clear where it doesn't glow: a shadow draws even at no
    /// radius, a copy that shows through anything faded over it.
    private func glow(_ strength: Double) -> Color { glows ? theme.color(.accent).opacity(strength) : .clear }

    // MARK: Switch

    /// Timer, Stopwatch, and Keep Awake, ⌘1 to ⌘3; Keep Awake's cup lights while the Mac is kept
    /// awake. A narrow column shortens Keep Awake to Awake.
    private var modeSwitch: some View {
        ViewThatFits(in: .horizontal) {
            modeSwitch(timer: "Minuteur", watch: "Chronomètre", awake: "Anti-veille")
            modeSwitch(timer: "Minuteur", watch: "Chrono", awake: "Veille")
            modeSwitch(timer: "Min.", watch: "Chrono", awake: "Veille")
        }
    }

    private func modeSwitch(timer title: String, watch: String, awake: String) -> some View {
        HStack(spacing: 2) {
            modeButton(title, .countdown, key: "1")
            modeButton(watch, .stopwatch, key: "2")
            modeButton("Alarme", .alarm, key: "3", lit: timer.alarms.contains { $0.enabled })
            modeButton(awake, .keepAwake, key: "4", lit: timer.keepsAwake || timer.autoHolds)
        }
        .padding(2)
        .themePlatter(0.08, in: RoundedRectangle(cornerRadius: theme.controls?.radius ?? 9, style: .continuous))
    }

    /// `lit` marks a mode that's running while another is showing.
    private func modeButton(_ title: String, _ mode: TimerFeature.Mode, key: KeyEquivalent, lit: Bool = false)
        -> some View
    {
        let chosen = timer.mode == mode
        let radius = max(0, (theme.controls?.radius ?? 9) - 2)
        return Button {
            timer.mode = mode
        } label: {
            HStack(spacing: 4) {
                if lit {
                    let mark = ThemeSymbol(mode == .alarm ? "alarm.fill" : "cup.and.saucer.fill").themeFont(.body, size: 10)
                    if chosen { mark } else { mark.foregroundStyle(.themeAccent) }
                }
                Text(title)
            }
            .fixedSize()
            .themeFont(.body, size: roomy ? 14 : 11.5, weight: .semibold)
            .themeSelectionInk(chosen, unlit: 0.62)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: roomy ? 36 : 24)
            .background {
                if chosen { SelectionMark(in: RoundedRectangle(cornerRadius: radius, style: .continuous)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key, modifiers: .command)
        .accessibilityLabel(lit ? "\(title), on" : title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    // MARK: Dial

    /// The dial. The ring and the time inside redraw once a second while the countdown runs on
    /// screen, without animating each step; starting, swapping, or changing a countdown sweeps the
    /// ring to its new length in 0.4 s, except with Reduce Motion.
    private func countdownDial(_ dial: Dial) -> some View {
        let countdown = timer.countdown
        return ZStack {
            if ringStyle == .arc, glows, countdown?.isRunning == true {
                // Soft light behind a running dial, past its frame so it never ends in an edge.
                RadialGradient(
                    colors: [theme.color(.accent).opacity(0.24), .clear], center: .center, startRadius: 0,
                    endRadius: dial.radius * 1.7
                )
                .padding(-dial.radius)
                .allowsHitTesting(false)
            }
            TimelineView(Self.ticks(countdown)) { context in
                let left = countdown.map { min($0.total, $0.remaining(at: context.date)) } ?? 0
                ZStack {
                    ring(lit: countdown.map { $0.total > 0 ? left / $0.total : 0 } ?? 0, dial)
                    dialCenter(countdown, left: left, dial)
                }
            }
            if dial.ringed {
                ForEach(Array(TimerFeature.presets.enumerated()), id: \.element) { index, seconds in
                    let angle = Double(index) * .pi / 4
                    preset(seconds)
                        .frame(width: Dial.chip.width, height: Dial.chip.height)
                        .position(
                            x: dial.width / 2 + dial.presetRadius * sin(angle),
                            y: dial.height / 2 - dial.presetRadius * cos(angle))
                }
            }
        }
        .frame(width: dial.width, height: dial.height)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: countdown)
    }

    /// Once a second while the countdown runs, just after each second turns so the digits change
    /// on time; hourly otherwise, which changes nothing.
    private static func ticks(_ countdown: Countdown?) -> PeriodicTimelineSchedule {
        guard let countdown, let end = countdown.endsAt else { return .periodic(from: .now, by: 3600) }
        return .periodic(from: end.addingTimeInterval(-countdown.total - 0.99), by: 1)
    }

    /// The ring in the theme's style, `lit` (0...1) of it in the accent from the top, clockwise.
    @ViewBuilder private func ring(lit: Double, _ dial: Dial) -> some View {
        let lit = min(max(lit, 0), 1)
        let line = ringStyle.line * dial.scale
        let side = dial.radius * 2
        switch ringStyle {
        case .arc:
            ZStack {
                Circle().stroke(.themeInk.opacity(0.12), lineWidth: line)
                Circle().trim(from: 0, to: lit).rotation(.degrees(-90))
                    .stroke(.themeAccent, style: StrokeStyle(lineWidth: line, lineCap: theme.seekBar.cap.lineCap))
                    .shadow(color: glow(0.7), radius: 8 * dial.scale)
                    .opacity(lit > 0 ? 1 : 0)  // a round end draws a dot for nothing
            }
            .frame(width: side, height: side)
        case .printed:
            ZStack {
                Ticks(
                    inner: dial.radius + 8 * dial.scale, minor: dial.radius + 11 * dial.scale,
                    major: dial.radius + 13 * dial.scale
                )
                .stroke(.themeInk.opacity(0.45), lineWidth: 1)
                Circle().stroke(.themeInk.opacity(0.32), lineWidth: 1).frame(width: side, height: side)
                Circle().trim(from: 0, to: lit).rotation(.degrees(-90))
                    .stroke(.themeAccent, lineWidth: line)
                    .frame(width: side, height: side)
            }
        case .blocks:
            let style = StrokeStyle(lineWidth: line)
            ZStack {
                BlockRing(lit: 1).stroke(.themeInk.opacity(0.22), style: style)
                BlockRing(lit: lit).stroke(.themeAccent, style: style)
                    .shadow(color: glow(0.55), radius: 5 * dial.scale)
                if theme.appearance == .light {
                    // A pale accent on a light sheet takes an edge in the ink.
                    BlockRing(lit: lit).stroke(style: style).stroke(.themeInk, lineWidth: 1.5)
                }
            }
            .frame(width: side, height: side)
        }
    }

    /// When the countdown rings, the time left, and its length, inside the ring; with no countdown,
    /// a prompt to pick one.
    private func dialCenter(_ countdown: Countdown?, left: TimeInterval, _ dial: Dial) -> some View {
        let small = max(10, 11 * dial.scale)
        // Inside the ring's line; the lines above and below the digits, where the ring is narrower.
        let inside = max(0, 2 * dial.radius - ringStyle.line * dial.scale)
        let label =
            if let countdown {
                (countdown.isRunning ? "" : "Paused, ")
                    + "\(Self.spoken(left)) restantes sur \(Self.spoken(countdown.total))"
            } else {
                "Aucun minuteur"
            }
        return VStack(spacing: 2 * dial.scale) {
            Group {
                if let end = countdown?.endsAt {
                    HStack(spacing: 3) {
                        ThemeSymbol("bell").themeFont(.body, size: small - 1, weight: .semibold)
                        Text(Self.clock(end))
                    }
                } else if countdown != nil {
                    Text("En pause")
                }
            }
            .themeFont(.body, size: small, weight: .semibold)
            .foregroundStyle(.themeInk.opacity(0.62))
            .frame(maxWidth: inside * 0.7)
            Text(formatTime(left))
                .themeFont(.display, size: ringStyle.digits * dial.scale, weight: .semibold, design: .rounded)
                .monospacedDigit()
                .opacity(countdown == nil ? 0.3 : countdown?.isRunning == true ? 1 : 0.5)
                // A terminal's numbers glow like phosphor.
                .shadow(color: ringStyle == .blocks ? glow(0.5) : .clear, radius: 6)
            Text(countdown.map { "left of \(Self.length($0.total))" } ?? "Choisis une durée")
                .themeFont(.body, size: small)
                .foregroundStyle(.themeInk.opacity(0.62))
                .frame(maxWidth: inside * 0.7)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(width: inside * 0.84)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// A preset around the dial: it starts its countdown, or swaps it for the running one (⌘Z
    /// swaps back), and is marked while it runs. Around a printed dial it's a numeral, like an hour
    /// on a clock face; elsewhere a chip.
    private func preset(_ seconds: TimeInterval) -> some View {
        let lit = timer.countdown?.total == seconds
        let printed = ringStyle == .printed
        let shape = RoundedRectangle(cornerRadius: theme.controls?.radius ?? Dial.chip.height / 2, style: .continuous)
        return Button {
            timer.start(seconds)
        } label: {
            Text(Self.length(seconds, short: true))
                .themeFont(printed ? .display : .body, size: printed ? 14 : 11, weight: lit ? .bold : .semibold)
                .monospacedDigit()
                .foregroundStyle(
                    lit && !marksUnder ? ThemeStyle.themeOnAccent : .themeInk.opacity(lit || !printed ? 1 : 0.64)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if lit { presetMark(shape) }
                }
                .themePlatter(printed ? 0 : 0.1, in: shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Lancer un minuteur de \(Self.spoken(seconds))")
        .accessibilityAddTraits(lit ? .isSelected : [])
    }

    /// What marks the running preset: the accent behind it, glowing on a dark sheet, or the
    /// theme's line or dot under it.
    @ViewBuilder private func presetMark(_ shape: some Shape) -> some View {
        if marksUnder {
            SelectionMark(in: shape)
        } else {
            shape.fill(.themeAccent).shadow(color: glow(0.6), radius: 7)
        }
    }

    /// Whether the theme marks a choice with a line or a dot under it, rather than the accent behind.
    private var marksUnder: Bool {
        theme.controls?.selection == .underline || theme.controls?.selection == .dot
    }

    // MARK: Countdown

    /// Beside the dial: the countdown, when it started and rings, its controls, whether the Mac is
    /// kept awake, and the minutes field at the foot. A shorter notch drops the times, then the field.
    private var countdownColumn: some View {
        ViewThatFits(in: .vertical) {
            countdownDetails(times: true, field: true)
            countdownDetails(times: false, field: true)
            countdownDetails(times: false, field: false)
        }
    }

    private func countdownDetails(times: Bool, field: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(timer.countdown.map { "\(Self.length($0.total)) timer" } ?? "Minuteur")
                .themeFont(.display, size: roomy ? 30 : 20, weight: .semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if times { countdownTimes.padding(.top, 3) }
            if let countdown = timer.countdown { countdownControls(countdown).padding(.top, 10) }
            if let until = timer.awakeUntil { awakeNote(until).padding(.top, 10) }
            Spacer(minLength: 8)
            if field { minutesField.frame(maxWidth: .infinity, alignment: roomy ? .center : .leading) }
            if roomy, field { Spacer(minLength: 8) }
        }
    }

    /// When the countdown started and when it rings, or what's left while it's paused, or how to
    /// start one.
    private var countdownTimes: some View {
        Group {
            if let countdown = timer.countdown, let end = countdown.endsAt {
                ViewThatFits(in: .horizontal) {
                    Text("Lancé à \(Self.clock(countdown.startedAt)) · sonne à \(Self.clock(end))")
                    Text("Sonne à \(Self.clock(end))")
                }
            } else if let countdown = timer.countdown {
                Text("En pause, \(formatTime(countdown.remaining)) restantes")
            } else {
                Text("Choisis une durée sur le cadran.")
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .themeFont(.body, size: 11)
        .foregroundStyle(.themeInk.opacity(0.62))
        .lineLimit(1)
    }

    /// Beside the ring alone: the countdown and its controls, or the presets to start one; the
    /// minutes field when there's room.
    private var compactCountdownColumn: some View {
        ViewThatFits(in: .vertical) {
            compactCountdown(extras: true)
            compactCountdown(extras: false)
        }
    }

    private func compactCountdown(extras: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let countdown = timer.countdown {
                Group {
                    if let end = countdown.endsAt {
                        Text("\(Self.length(countdown.total)) · sonne à \(Self.clock(end))")
                    } else {
                        Text("\(Self.length(countdown.total)) · en pause")
                    }
                }
                .themeFont(.body, size: 11, weight: .semibold)
                .foregroundStyle(.themeInk.opacity(0.62))
                .lineLimit(1)
                countdownControls(countdown)
            } else {
                presetGrid
            }
            if extras {
                if let until = timer.awakeUntil { awakeNote(until) }
                Spacer(minLength: 0)
                minutesField
            }
        }
    }

    /// The presets in two rows of four, beside a ring with no room for them around it.
    private var presetGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(TimerFeature.presets, id: \.self) { seconds in
                gridChip(Text(Self.length(seconds))) { timer.start(seconds) }
                    .accessibilityLabel("Lancer un minuteur de \(Self.spoken(seconds))")
            }
        }
    }

    /// Pause or resume, a minute more, and cancel (⌘⌫); a narrow column words the last two shorter.
    private func countdownControls(_ countdown: Countdown) -> some View {
        ViewThatFits(in: .horizontal) {
            countdownControls(countdown, words: 2)
            countdownControls(countdown, words: 1)
            countdownControls(countdown, words: 0)
        }
    }

    /// `words` is how many of "+1 min" and "Cancel" keep their words; the rest shorten.
    private func countdownControls(_ countdown: Countdown, words: Int) -> some View {
        HStack(spacing: 6) {
            primary(
                countdown.isRunning ? "Pause" : "Reprendre", symbol: countdown.isRunning ? "pause.fill" : "play.fill"
            ) {
                countdown.isRunning ? timer.pause() : timer.resume()
            }
            chip(words > 0 ? "+1 min" : "+1m", help: "Ajouter une minute", action: timer.addMinute)
            chip(words > 1 ? "Annuler" : nil, symbol: "xmark", help: "Annuler", action: timer.cancel)
                .keyboardShortcut(.delete, modifiers: .command)
        }
    }

    /// Any length: three wheels for hours, minutes and seconds, then Start (Return).
    private var minutesField: some View {
        let empty = hours == 0 && minutes == 0 && seconds == 0
        return AdaptiveStack(vertical: roomy, spacing: roomy ? 12 : 8) {
            TimeWheels(hours: $hours, minutes: $minutes, seconds: $seconds, large: roomy)
            Button {
                if !empty { timer.start(TimeInterval(hours * 3600 + minutes * 60 + seconds)) }
            } label: {
                ThemeSymbol("play.fill").themeFont(.body, size: roomy ? 20 : 12, weight: .bold)
                    .foregroundStyle(theme.color(.onAccent))
                    .frame(width: roomy ? 54 : 32, height: roomy ? 54 : 32)
                    .background(Circle().fill(theme.color(.accent)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .disabled(empty)
            .opacity(empty ? 0.4 : 1)
            .accessibilityLabel("Lancer le minuteur")
            .help("Lance un minuteur de cette durée (Return). ⌘⌫ annule, ⌘1 à ⌘4 changent de mode, ⌘Z rétablit un minuteur remplacé.")
        }
    }

    /// ⌘Z brings back the countdown a preset replaced, while the notch has the keyboard.
    @ViewBuilder private var undoSwapKey: some View {
        if timer.replaced != nil {
            Button("Annuler", action: timer.undoSwap)
                .keyboardShortcut("z", modifiers: .command)
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// While the Mac is kept awake, until when.
    private func awakeNote(_ until: Date) -> some View {
        HStack(spacing: 5) {
            ThemeSymbol("cup.and.saucer.fill")
                .themeFont(.body, size: 10)
                .foregroundStyle(.themeAccent)
            Text("Mac éveillé jusqu'à \(until == .distantFuture ? "désactivation" : Self.clock(until))")
        }
        .themeFont(.body, size: 11)
        .foregroundStyle(.themeInk.opacity(0.62))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: Alarm

    /// Where the dial is: when the next alarm rings, and in how long.
    private func alarmClock(large: Bool) -> some View {
        VStack(spacing: 6) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if let next = timer.nextAlarm(after: context.date) {
                    Text(next.alarm.timeText)
                        .themeFont(.numbers, size: roomy ? 84 : large ? 40 : 30, weight: .semibold, design: .rounded)
                        .contentTransition(.numericText())
                    Text("sonne dans \(Self.until(next.at, from: context.date))")
                        .themeFont(.body, size: roomy ? 15 : 11).foregroundStyle(.themeInk.opacity(0.62))
                } else {
                    ThemeSymbol("alarm").themeFont(.body, size: roomy ? 64 : large ? 30 : 22).foregroundStyle(.themeInk.opacity(0.35))
                    Text("Aucune alarme").themeFont(.body, size: roomy ? 15 : 11).foregroundStyle(.themeInk.opacity(0.62))
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The wheels for a new alarm, the days it repeats on, and every alarm below.
    private var alarmColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: roomy ? 20 : 10) {
                TimeWheels(hours: $alarmHour, minutes: $alarmMinute, large: roomy)
                primary("Ajouter", symbol: "plus") {
                    timer.addAlarm(hour: alarmHour, minute: alarmMinute, days: alarmDays)
                }
                .keyboardShortcut(.defaultAction)
            }
            dayChips
            if !timer.alarms.isEmpty { alarmList }
        }
    }

    /// Lundi to dimanche, in the order the week starts on; none lit rings once.
    private var dayChips: some View {
        let first = Calendar.current.firstWeekday
        let order = (0..<7).map { (first - 1 + $0) % 7 + 1 }
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        return HStack(spacing: roomy ? 6 : 3) {
            ForEach(order, id: \.self) { day in
                let on = alarmDays.contains(day)
                let ink: Color = on ? theme.color(.onAccent) : theme.color(.ink).opacity(0.6)
                let back: Color = on ? theme.color(.accent) : theme.color(.ink).opacity(0.1)
                Button {
                    if on { alarmDays.remove(day) } else { alarmDays.insert(day) }
                } label: {
                    Text(symbols[day - 1].uppercased())
                        .themeFont(.body, size: roomy ? 12 : 10, weight: .bold)
                        .frame(width: roomy ? 30 : 20, height: roomy ? 30 : 20)
                        .foregroundStyle(ink)
                        .background(Circle().fill(back))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .help("Les jours de répétition ; aucun jour : une seule fois")
    }

    private var alarmList: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(timer.alarms) { alarm in
                    AlarmRow(
                        alarm: alarm, days: Self.days(alarm.days), roomy: roomy, toggle: { timer.toggleAlarm(alarm.id) },
                        remove: { timer.removeAlarm(alarm.id) })
                }
            }
            .padding(.vertical, 2)
        }
        .fadingEdges()
    }

    /// "Une fois", "Tous les jours", or the days named.
    static func days(_ days: Set<Int>) -> String {
        if days.isEmpty { return "Une fois" }
        if days.count == 7 { return "Tous les jours" }
        if days == [2, 3, 4, 5, 6] { return "En semaine" }
        if days == [1, 7] { return "Week-end" }
        let calendar = Calendar.current
        let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        return order.filter(days.contains).map { calendar.shortStandaloneWeekdaySymbols[$0 - 1] }.joined(separator: " ")
    }

    /// "2 h 30 min" or "12 min", until `date`.
    static func until(_ date: Date, from now: Date) -> String {
        let minutes = max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60 > 0 ? "\(minutes % 60) min" : "")" : "\(minutes) min"
    }

    // MARK: Stopwatch

    /// The stopwatch's time where the dial is. Tenths need ten redraws a second, only while it runs
    /// on screen.
    private func stopwatchClock(large: Bool) -> some View {
        let watch = timer.stopwatch
        return TimelineView(.periodic(from: .now, by: watch.isRunning ? 0.1 : 3600)) { context in
            RollingTime(watch.elapsed(at: context.date), tenths: true)
                .themeFont(.numbers, size: roomy ? 84 : large ? 40 : 30, weight: .semibold, design: .rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Start or pause, then lap or reset, over every lap.
    private var stopwatchColumn: some View {
        let watch = timer.stopwatch
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                primary(watch.isRunning ? "Pause" : "Démarrer", symbol: watch.isRunning ? "pause.fill" : "play.fill") {
                    timer.toggleStopwatch()
                }
                if watch.isRunning {
                    chip("Tour", help: "Tour") { timer.lap() }
                } else {
                    chip("Réinitialiser", help: "Réinitialiser", action: timer.resetStopwatch)
                        .disabled(watch.elapsed(at: .now) == 0)
                }
            }
            if !watch.laps.isEmpty { lapList(watch.laps) }
        }
    }

    /// Every lap, newest first, scrolling once they outgrow the notch. It sits outside the timeline,
    /// so it isn't rebuilt ten times a second.
    private func lapList(_ laps: [TimeInterval]) -> some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(laps.indices.reversed(), id: \.self) { index in
                    let split = laps[index] - (index > 0 ? laps[index - 1] : 0)
                    HStack {
                        Text("Tour \(index + 1)")
                        Spacer()
                        Text(formatTime(split, tenths: true)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .themeFont(.body, size: roomy ? 15 : 11)
            .foregroundStyle(.themeInk.opacity(0.6))
            .padding(.vertical, 6)
        }
        .fadingEdges()
    }

    // MARK: Keep awake

    /// How long the Mac stays awake, where the dial is: the time left, or a cup while it's on until
    /// turned off, or off.
    private func awakeClock(large: Bool) -> some View {
        VStack(spacing: 6) {
            if let until = timer.awakeUntil, until != .distantFuture {
                // Redraws once a second, and only while it's on screen.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    RollingTime(until.timeIntervalSince(context.date), countsDown: true)
                        .themeFont(.numbers, size: roomy ? 76 : large ? 40 : 30, weight: .semibold, design: .rounded)
                }
                Text("jusqu'à \(Self.clock(until))")
                    .themeFont(.body, size: roomy ? 15 : 11)
                    .foregroundStyle(.themeInk.opacity(0.62))
            } else {
                ThemeSymbol("cup.and.saucer.fill")
                    .themeFont(.body, size: roomy ? 64 : large ? 30 : 22)
                    .foregroundStyle(timer.keepsAwake || timer.autoHolds ? ThemeStyle.themeAccent : .themeInk.opacity(0.35))
                Text(timer.keepsAwake ? "Jusqu'à désactivation" : timer.autoHolds ? awakeReason : "Veille normale")
                    .themeFont(.body, size: roomy ? 15 : 11)
                    .foregroundStyle(.themeInk.opacity(0.62))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// While it's on: turn it off, or half an hour more; while it's off, how long to stay awake. A
    /// shorter notch drops the explanation.
    private var awakeColumn: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: roomy ? 14 : 10) {
                if let until = timer.awakeUntil {
                    awakeControls(until, explained: roomy)
                } else {
                    awakePresets(explained: roomy)
                }
                switchRow("Laisser l'écran s'éteindre", isOn: Bindable(timer).screenFree,
                          help: "Le Mac reste éveillé, mais l'écran s'éteint comme d'habitude")
                Rectangle().fill(.themeInk.opacity(0.1)).frame(height: 1)
                autoSection
            }
            // Clear of the top fade, so the first line reads whole under the mode switch.
            .padding(.top, 12)
            .padding(.bottom, 8)
        }
        .scrollIndicators(.never)
        .fadingEdges()
    }

    /// The Mac up while something works, the screen free to go dark: which sources count, and what
    /// holds it now.
    private var autoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            switchRow("Éveillé tant qu'une activité tourne", isOn: Bindable(timer).autoAwake,
                      help: "Le Mac ne se met pas en veille tant qu'une activité cochée travaille ; l'écran peut s'éteindre")
            if timer.autoAwake {
                FlowChips(spacing: 6) {
                    ForEach(AwakeSource.allCases, id: \.self) { source in sourceChip(source) }
                }
                .transition(.opacity)
                HStack(spacing: 6) {
                    Circle().fill(timer.autoHolds ? AnyShapeStyle(ThemeStyle.themeAccent) : AnyShapeStyle(.themeInk.opacity(0.3)))
                        .frame(width: 6, height: 6)
                    Text(autoStatus)
                        .themeFont(.body, size: roomy ? 13 : 11)
                        .foregroundStyle(.themeInk.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .transition(.opacity)
            }
        }
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2), value: timer.autoAwake)
    }

    /// Under the cup: what keeps the Mac up, "Claude travaille".
    private var awakeReason: String {
        guard let first = timer.autoReasons.first else { return "Veille dans 2 min" }
        let text = timer.autoReasons.map(\.reason).joined(separator: ", ")
        return first == .downloads ? "Un téléchargement est en cours" + (timer.autoReasons.count > 1 ? "…" : "") : text
    }

    private var autoStatus: String {
        let reasons = timer.autoReasons
        if !reasons.isEmpty {
            return "Mac éveillé : " + reasons.map(\.reason).joined(separator: ", ") + "."
        }
        return timer.autoHolds ? "Plus rien ne tourne : veille dans 2 min." : "Rien ne tourne : veille normale."
    }

    private func sourceChip(_ source: AwakeSource) -> some View {
        let on = timer.autoSources.contains(source)
        let busy = on && timer.busySources.contains(source)
        return Button {
            timer.autoSources.formSymmetricDifference([source])
        } label: {
            HStack(spacing: 5) {
                ThemeSymbol(source.symbol).themeFont(.body, size: roomy ? 12 : 10, weight: .semibold)
                Text(source.title)
                if busy { Circle().fill(ThemeStyle.themeAccent).frame(width: 5, height: 5) }
            }
            .fixedSize()
            .themeFont(.body, size: roomy ? 13 : 11, weight: .semibold)
            .foregroundStyle(on ? AnyShapeStyle(.themeInk) : AnyShapeStyle(.themeInk.opacity(0.4)))
            .padding(.horizontal, roomy ? 12 : 9)
            .frame(height: roomy ? 32 : 24)
            .themePlatter(on ? 0.14 : 0.05, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PlayerPressStyle(diameter: 0))
        .help(on ? "Ne plus compter \(source.title)" : "Compter \(source.title)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>, help: String) -> some View {
        Toggle(isOn: isOn) {
            Text(title).themeFont(.body, size: roomy ? 13.5 : 11.5, weight: .medium)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .tint(ThemeStyle.themeAccent)
        .help(help)
    }

    private func awakeControls(_ until: Date, explained: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                primary("Turn Off", symbol: nil, action: timer.allowSleep)
                if until != .distantFuture {
                    chip("+30 min", help: "Trente minutes de plus") { timer.extendAwake() }
                }
            }
            if explained {
                explanation(
                    until == .distantFuture
                        ? (timer.screenFree ? "Le Mac reste éveillé jusqu'à désactivation, l'écran peut s'éteindre." : "Le Mac et l'écran restent allumés jusqu'à désactivation.")
                        : (timer.screenFree ? "Le Mac reste éveillé jusque-là, l'écran peut s'éteindre." : "Le Mac et l'écran restent allumés jusque-là."))
            }
        }
    }

    private func awakePresets(explained: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if explained {
                explanation(timer.screenFree ? "Empêche le Mac de se mettre en veille ; l'écran s'éteint comme d'habitude." : "Empêche le Mac et l'écran de se mettre en veille.")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(TimerFeature.awakePresets, id: \.self) { seconds in
                    gridChip(Text(Self.length(seconds))) { timer.keepAwake(for: seconds) }
                        .accessibilityLabel("Keep awake for \(Self.spoken(seconds))")
                }
                gridChip(ThemeSymbol("infinity")) { timer.keepAwake(for: nil) }
                    .help("Jusqu'à désactivation")
                    .accessibilityLabel("Rester éveillé jusqu'à désactivation")
            }
        }
    }

    private func explanation(_ text: String) -> some View {
        Text(text)
            .themeFont(.body, size: roomy ? 13 : 11)
            .foregroundStyle(.themeInk.opacity(0.62))
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Controls

    /// The main control: in the ink where the theme leaves controls plain (Black), else in the
    /// accent, with its text in what sits on that.
    private func primary(_ title: String, symbol: String?, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.controls?.radius ?? 14, style: .continuous)
        let inked = theme.controls == nil
        return Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { ThemeSymbol(symbol).themeFont(.body, size: 10, weight: .bold) }
                Text(title)
            }
            .fixedSize()  // never cut short: a narrow column picks shorter words instead
            .themeFont(.body, size: roomy ? 14.5 : 12, weight: .semibold)
            .foregroundStyle(inked ? theme.surface.color.color : theme.color(.onAccent))
            .padding(.horizontal, roomy ? 14 : 11)
            .frame(height: roomy ? 40 : 28)
            .background(inked ? theme.color(.ink) : theme.color(.accent), in: shape)
            .themePlatter(0.14, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    /// A control on the theme's platter, in words, or as `symbol` alone when `title` is nil.
    private func chip(_ title: String?, symbol: String? = nil, help: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Group {
                if let title {
                    Text(title)
                } else if let symbol {
                    ThemeSymbol(symbol)
                }
            }
            .fixedSize()
            .themeFont(.body, size: roomy ? 14 : 12, weight: .semibold)
            .padding(.horizontal, title == nil ? (roomy ? 13 : 9) : (roomy ? 15 : 10))
            .frame(height: roomy ? 40 : 28)
            .themePlatter(0.1, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    /// A choice in a grid of them, as wide as its column.
    private func gridChip(_ label: some View, tall: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label
                .themeFont(.body, size: roomy ? 15 : 11.5, weight: .semibold)
                .frame(maxWidth: .infinity, minHeight: roomy ? (tall ? 84 : 52) : 24)
                .themePlatter(0.1, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Words

    /// "25 min" or "1 hr"; `short`, "25m" or "1h".
    static func length(_ seconds: TimeInterval, short: Bool = false) -> String {
        Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: short ? .narrow : .abbreviated))
    }

    /// "17 minutes, 42 seconds", for VoiceOver.
    static func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.up)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    /// "4:32 PM", as the Mac writes times.
    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// The seconds that typed minutes ask for ("25", "1.5", "1,5"), or nil for anything that isn't
    /// a length from a second to a day.
    static func seconds(fromMinutes text: String) -> TimeInterval? {
        let typed = text.trimmingCharacters(in: .whitespaces).replacing(",", with: ".")
        guard let minutes = Double(typed), minutes.isFinite else { return nil }
        let seconds = (minutes * 60).rounded()
        return (1...86_400).contains(seconds) ? seconds : nil
    }
}

/// The dial's size in the space the tab has. With room, the presets ring it as in the mock, scaled
/// to the height (up to 1.25 times) while the column beside it keeps its width; in a shorter notch
/// the ring fills the height alone.
private struct Dial {
    static let gap: CGFloat = 14
    /// A preset around the dial.
    static let chip = CGSize(width: 36, height: 20)
    /// What the column beside the dial needs for the switch and the controls.
    private static let column: CGFloat = 176
    /// Beside the ring alone, the column holds the presets too.
    private static let compactColumn: CGFloat = 200

    let ringed: Bool
    /// The mock's dial is 1.
    let scale: CGFloat
    let width: CGFloat
    let height: CGFloat
    /// Where the presets' centers sit.
    let presetRadius: CGFloat

    /// `reach` is how far the ring draws from its center at the mock's scale.
    init(fitting size: CGSize, reach: CGFloat, cap: CGFloat = 1.25) {
        // The presets sit 26 pt out from the ring, which clears the diagonal ones, plus half a chip.
        let outer = min((size.height - 74) / 2, (size.width - Self.column - Self.gap - 90) / 2, cap * reach)
        ringed = outer >= 0.55 * reach
        if ringed {
            scale = outer / reach
            presetRadius = outer + 26
            width = 2 * outer + 90
            height = 2 * outer + 74
        } else {
            let side = max(0, min(size.height, size.width - Self.compactColumn - Self.gap))
            scale = max(0, side / 2 - 1) / reach
            presetRadius = 0
            width = side
            height = side
        }
    }

    /// The ring's centerline, 78 pt in the mock.
    var radius: CGFloat { 78 * scale }
}

/// How the dial draws its ring, from the theme's shapes: square controls cut it into blocks
/// (Terminal), a light sheet prints it thin with minute ticks (Paper), and the rest draw a thick arc
/// that glows on a dark sheet (Black).
private enum RingStyle {
    case arc, printed, blocks

    init(_ theme: Theme) {
        if theme.controls?.radius == 0 {
            self = .blocks
        } else {
            self = theme.appearance == .light ? .printed : .arc
        }
    }

    /// The ring's line at the mock's scale.
    var line: CGFloat {
        switch self {
        case .arc: 11
        case .printed: 3
        case .blocks: 12
        }
    }

    /// How far it draws from its center at the mock's scale: its 78 pt radius, and half its line or
    /// its ticks.
    var reach: CGFloat { self == .printed ? 78 + 13 : 78 + line / 2 }

    /// The time left's size at the mock's scale, for each style's face: SF Rounded, Newsreader, and
    /// IBM Plex Mono draw the same digits this wide.
    var digits: CGFloat {
        switch self {
        case .arc: 44
        case .printed: 50
        case .blocks: 36
        }
    }
}

/// The ring cut into forty square-ended blocks, `lit` (0...1) of them from the top going clockwise.
/// It animates by lighting them in turn.
private struct BlockRing: Shape {
    var lit: Double

    var animatableData: Double {
        get { lit }
        set { lit = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        // A block every 9°, 6.5° long, lit once all of it is inside.
        let count = lit * 360 < 6.5 ? 0 : min(40, Int((lit * 360 - 6.5) / 9) + 1)
        return Path { path in
            for block in 0..<count {
                let start = Angle.degrees(Double(block) * 9 - 90)
                let end = start + .degrees(6.5)
                path.move(
                    to: CGPoint(x: center.x + radius * cos(start.radians), y: center.y + radius * sin(start.radians)))
                path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
            }
        }
    }
}

/// A printed dial's minute marks: sixty around the ring, every fifth longer.
private struct Ticks: Shape {
    let inner: CGFloat
    let minor: CGFloat
    let major: CGFloat

    func path(in rect: CGRect) -> Path {
        Path { path in
            for minute in 0..<60 {
                let angle = Double(minute) * .pi / 30
                let (x, y) = (sin(angle), -cos(angle))
                let outer = minute % 5 == 0 ? major : minor
                path.move(to: CGPoint(x: rect.midX + inner * x, y: rect.midY + inner * y))
                path.addLine(to: CGPoint(x: rect.midX + outer * x, y: rect.midY + outer * y))
            }
        }
    }
}

/// One alarm in the list: its time and days, a switch, and a way to delete it.
private struct AlarmRow: View {
    let alarm: AlarmEntry
    let days: String
    var roomy = false
    let toggle: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(alarm.timeText)
                .themeFont(.numbers, size: roomy ? 22 : 15, weight: .semibold, design: .rounded)
                .monospacedDigit()
                .opacity(alarm.enabled ? 1 : 0.45)
            Text(days).themeFont(.body, size: roomy ? 13 : 10.5).foregroundStyle(.themeInk.opacity(0.55)).lineLimit(1)
            Spacer(minLength: 0)
            Toggle("", isOn: Binding(get: { alarm.enabled }, set: { _ in toggle() }))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            Button(action: remove) {
                ThemeSymbol("xmark").themeFont(.body, size: 9.5, weight: .bold)
                    .foregroundStyle(.themeInk.opacity(0.5))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Supprimer l'alarme de \(alarm.timeText)")
        }
        .accessibilityElement(children: .combine)
    }
}

/// A row, or a column when `vertical`, of the same views.
private struct AdaptiveStack<Content: View>: View {
    let vertical: Bool
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        if vertical {
            VStack(spacing: spacing) { content }
        } else {
            HStack(spacing: spacing) { content }
        }
    }
}

/// Chips that wrap onto as many lines as they need.
private struct FlowChips: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, point) in arrange(width: bounds.width, subviews).points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + line), points)
    }
}
