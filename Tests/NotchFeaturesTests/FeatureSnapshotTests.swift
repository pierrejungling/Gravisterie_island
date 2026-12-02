// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI
import Testing

@testable import NotchFeatures

/// Renders each feature tab with sample data inside a notch-sized black panel. Always checks that
/// it draws; with SNAPSHOT_DIR set, also writes PNGs there for eyeballing.
@MainActor
struct FeatureSnapshotTests {
    /// The content area of an expanded notch.
    private let size = CGSize(width: 428, height: 200)
    /// The content area of the smallest open notch.
    private static let smallest = CGSize(width: 350, height: 102)
    /// The content area of the largest open notch.
    private static let large = CGSize(width: 696, height: 400)

    @Test func mediaWithATrack() throws {
        let media = MediaFeature(bundle: Bundle(for: SnapshotMarker.self))
        media.receive(
            NowPlaying(
                title: "Midnight City", artist: "M83", album: "Hurry Up, We're Dreaming", isPlaying: true,
                duration: 243, elapsed: 61, timestamp: Date(), artwork: Self.sampleArtwork(),
                appBundleID: "com.apple.Music", shuffle: true, repeatMode: .all))
        #expect(media.artwork != nil, "artwork is decoded into a thumbnail")
        try render(media.view, name: "media-playing")
    }

    @Test func mediaWithNothingPlaying() throws {
        try render(MediaFeature(bundle: Bundle(for: SnapshotMarker.self)).view, name: "media-idle")
    }

    @Test func shelfWithFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ShelfSnapshot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = try ["Invoice.pdf", "Screenshot.png", "Notes.txt", "Archive.zip"].map { name in
            let url = folder.appending(path: name)
            try Data(name.utf8).write(to: url)
            return url
        }
        let shelf = ShelfFeature(storeURL: folder.appending(path: "shelf.json"))
        shelf.add(files)
        try FileManager.default.removeItem(at: files[3])
        shelf.phase = .foreground  // Archive.zip now shows as missing
        try render(shelf.view, name: "shelf")
    }

    @Test func clipboardOffThenWithAHistory() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ClipboardSnapshot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pasteboard = NSPasteboard(name: .init("ClipboardSnapshot.\(UUID().uuidString)"))
        let clipboard = ClipboardFeature(
            pasteboard: pasteboard, defaults: UserDefaults(suiteName: "CS-\(UUID())")!,
            storeURL: folder.appending(path: "clipboard.json"), imagesURL: folder.appending(path: "Clipboard"),
            frontmostApp: { ("com.apple.Safari", "Safari") })
        clipboard.phase = .foreground
        try render(clipboard.view, name: "clipboard-off")
        clipboard.startRecording()
        for text in ["Meeting at 4 in the big room", "https://github.com/niyamvora/ILoveNotch", "make install"] {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            clipboard.check()
        }
        // A wide image, to fit to a card's width, and a color, to show as its swatch.
        let picture = NSImage(size: NSSize(width: 480, height: 270), flipped: false) { rect in
            NSGradient(colors: [.systemIndigo, .systemOrange])?.draw(in: rect, angle: 30)
            return true
        }
        pasteboard.clearContents()
        pasteboard.writeObjects([picture])
        clipboard.check()
        pasteboard.clearContents()
        pasteboard.setString("#FF8A4C", forType: .string)
        clipboard.check()
        clipboard.toggleFavorite(try #require(clipboard.items.last))
        clipboard.setColor(ClipColor.sand.rawValue, for: try #require(clipboard.items.last))
        try render(clipboard.view, name: "clipboard")
    }

    /// The tab as the notch shows it in `theme`: its ink on its surface, in the content area.
    private func inNotch(_ view: some View, size: CGSize, theme: Theme) -> some View {
        view
            .frame(width: size.width, height: size.height)
            .padding(16)
            .background(theme.surface.color.color)
            .foregroundStyle(.themeInk)
            .environment(\.colorScheme, theme.appearance.colorScheme)
            .environment(\.theme, theme)
    }

    /// The player in every bundled theme (`<id>-media`), where a theme's type, seek line, and
    /// waveform show most.
    @Test(arguments: Themes.all.map(\.id))
    func everyThemeDrawsThePlayer(id: String) throws {
        let media = MediaFeature(bundle: Bundle(for: SnapshotMarker.self))
        media.receive(
            NowPlaying(
                title: "Midnight City", artist: "M83", album: "Hurry Up, We're Dreaming", isPlaying: true,
                duration: 243, elapsed: 61, timestamp: Date(), artwork: Self.sampleArtwork(),
                appBundleID: "com.apple.Music", shuffle: true, repeatMode: .all))
        try render(media.view, name: "\(id)-media", theme: Themes.theme(id))
    }

    /// A light theme's ink on its sheet, in Paper's timer.
    @Test func theTimerReadsInALightTheme() throws {
        try render(TimerFeature().view, name: "paper-timer", theme: Themes.theme("paper"))
    }

    @Test func timerPresetsAndARunningCountdown() throws {
        let timer = TimerFeature()
        try render(timer.view, name: "timer-presets")
        timer.start(25 * 60)
        try render(timer.view, name: "timer-running")
        timer.mode = .stopwatch
        timer.toggleStopwatch(now: Date(timeIntervalSinceNow: -83.4))
        timer.lap(now: Date(timeIntervalSinceNow: -41))
        try render(timer.view, name: "stopwatch")
    }

    @Test func keepAwakeOffTimedAndUntilTurnedOff() throws {
        let timer = TimerFeature()
        timer.mode = .keepAwake
        try render(timer.view, name: "keep-awake")
        timer.keepAwake(for: 2 * 3600)
        try render(timer.view, name: "keep-awake-timed")
        timer.keepAwake(for: nil)
        try render(timer.view, name: "keep-awake-on")
        timer.allowSleep()
        timer.autoAwake = true
        timer.report(.claude, busy: true)
        try render(timer.view, name: "keep-awake-auto")
        timer.autoAwake = false
        timer.report(.claude, busy: false)
    }

    /// A month of made-up traffic, busiest in the evenings, then a download ramping up over the last
    /// minute; each range of the chart, and the tab with nothing recorded yet.
    @Test func networkLiveAndItsHistory() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "NetworkSnapshot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var counters = ["en0": Traffic()]
        let network = NetworkFeature(
            defaults: UserDefaults(suiteName: "NS-\(UUID())")!, storeURL: folder.appending(path: "network.sqlite"),
            netSpeedURL: nil, readCounters: { counters })
        network.phase = .foreground
        try render(network.view, name: "network-empty")
        network.phase = .stopped
        let now = Date.now
        for hour in stride(from: 30 * 24, through: 1, by: -1) {
            let evening = max(0, sin(Double(hour % 24) / 24 * .pi * 2 - 1.2))
            let noise = abs(sin(Double(hour) * 12.9898)) * 0.7
            counters["en0"]?.down += Int64(400_000_000 * (evening + noise) + 20_000_000)
            counters["en0"]?.up += Int64(60_000_000 * (evening + noise * 0.5) + 5_000_000)
            network.receive(counters, at: now - TimeInterval(hour * 3600) - 61)
        }
        for second in stride(from: 60, through: 0, by: -1) {
            let ramp = min(1, Double(60 - second) / 25)
            counters["en0"]?.down += Int64(24_000_000 * ramp * (0.85 + 0.15 * sin(Double(second))))
            counters["en0"]?.up += Int64(900_000 + 500_000 * abs(sin(Double(second) / 3)))
            network.receive(counters, at: now - TimeInterval(second))
        }
        network.phase = .foreground
        for range in HistoryRange.allCases {
            network.range = range
            try render(network.view, name: range == .day ? "network" : "network-\(range.rawValue)", settles: true)
        }
        network.phase = .stopped
    }

    @Test func notesWithAFewNotes() throws {
        let notes = NotesFeature(
            directory: FileManager.default.temporaryDirectory.appending(path: "N-\(UUID())"),
            defaults: UserDefaults(suiteName: "N-\(UUID())")!)
        notes.phase = .foreground
        try render(notes.view, name: "notes-empty")
        for text in ["Groceries\n- oat milk\n- coffee", "Ideas for the notch", "Meeting notes\nShip Phase 4"] {
            notes.update(notes.add(), text: text)
        }
        try render(notes.view, name: "notes")
        notes.search = "milk"  // search stays open while it has text
        try render(notes.view, name: "notes-searching")
        notes.search = ""
        let id = notes.add()
        notes.update(id, text: "Trip\n- [ ] passport\n- [x] tickets\n- socks")
        notes.setColor(id, .mint)
        try render(notes.view, name: "notes-checklist")
    }

    @Test func tasksWithACompletedSection() throws {
        let tasks = TasksFeature(eventStore: EventStore(), defaults: UserDefaults(suiteName: "T-\(UUID())")!)
        let now = Date.now
        tasks.show(
            tasks: [
                TaskItem(id: "1", title: "Send the invoice", due: now - 3600),
                TaskItem(id: "2", title: "Book flights", due: now + 86_400),
                TaskItem(id: "3", title: "Water the plants"),
            ],
            completed: [
                TaskItem(id: "4", title: "Ship Phase 4", completed: now - 600),
                TaskItem(id: "5", title: "Renew passport", completed: now - 90_000),
            ])
        try render(tasks.view, name: "tasks")
        tasks.show(
            tasks: [TaskItem(id: "6", title: "Stand-up", due: now, hasTime: true, priority: .high)], completed: [],
            alerting: TaskItem(id: "6", title: "Stand-up", due: now, hasTime: true))
        try render(tasks.view, name: "tasks-alert")
    }

    @Test func calendarWithEventsAndTasks() throws {
        let calendar = CalendarFeature(eventStore: EventStore(), defaults: UserDefaults(suiteName: "C-\(UUID())")!)
        let now = Date.now
        calendar.show(
            events: [
                DayEvent(
                    id: "1", title: "Design review", start: now - 1800, end: now + 1800,
                    color: RGB(red: 0.3, green: 0.6, blue: 1)),
                DayEvent(id: "2", title: "Gym", start: now + 7200, end: now + 10_800),
            ],
            dueTasks: [TaskItem(id: "3", title: "Pay rent", due: Calendar.current.startOfDay(for: now))])
        try render(calendar.view, name: "calendar")
        try render(CalendarView(calendar: calendar, editing: "2"), name: "calendar-editing")
        calendar.show(events: [DayEvent(id: "2", title: "Gym", start: now + 7200, end: now + 10_800)])
        let small = CalendarView(calendar: calendar, editing: "2")
        try render(small, name: "calendar-editing-smallest", size: Self.smallest)
    }

    @Test func calendarWithAMeetingToJoin() throws {
        let calendar = CalendarFeature(eventStore: EventStore(), defaults: UserDefaults(suiteName: "C-\(UUID())")!)
        let now = Date.now
        let meet = MeetingLink(URL(string: "https://meet.google.com/abc-defg-hij")!)
        calendar.show(events: [
            DayEvent(id: "1", title: "Standup", start: now - 7200, end: now - 6300, meeting: meet),
            DayEvent(id: "2", title: "Design review", start: now + 240, end: now + 3840, meeting: meet),
            DayEvent(id: "3", title: "Lunch with Sam", start: now + 7200, end: now + 10_800),
        ])
        try render(calendar.view, name: "calendar-meeting")
    }

    @Test func eventKitTabsBeforeAccess() throws {
        let store = EventStore()
        try render(CalendarFeature(eventStore: store).view, name: "calendar-no-access")
        try render(TasksFeature(eventStore: store).view, name: "tasks-no-access")
        try render(ShortcutsFeature().view, name: "shortcuts-loading")
    }

    @Test func prompterEditingThenReading() async throws {
        let prompter = PrompterFeature(defaults: UserDefaults(suiteName: "P-\(UUID())")!)
        prompter.phase = .foreground
        try render(prompter.view, name: "prompter-empty")
        prompter.script =
            "Good morning, everyone. Today we're launching the notch teleprompter. It follows your voice as you "
            + "read, scrolls at your pace, and stays out of screen sharing while your script is up."
        prompter.mode = .scroll  // no microphone
        prompter.speed = 3
        prompter.start()
        #expect(await eventually { prompter.current >= 6 }, "Scroll moves on by itself")
        prompter.pause()
        try render(prompter.view, name: "prompter-reading", settles: true)
        // A light highlight on a dark sheet: the current word takes onHighlight.
        try render(
            prompter.view, name: "bento-prompter-reading", size: size, settles: true, theme: Themes.theme("bento"))
    }

    @Test func respirePrinterAndMirrorTabs() throws {
        try render(RespireFeature().view, name: "respire")
        try render(RespireFeature().view, name: "respire-tall", size: CGSize(width: 696, height: 620), settles: true)
        let defaults = UserDefaults(suiteName: "audit-\(UUID().uuidString)")!
        try render(MirrorFeature(defaults: defaults).view, name: "mirror")
        let printer = PrinterFeature(sessions: BambuSessionStore(load: { nil }, save: { _ in }), defaults: defaults)
        try render(printer.view, name: "printer-signin")
    }

    @Test func timerWheelsAndAlarms() throws {
        let timer = TimerFeature(defaults: UserDefaults(suiteName: "timer-snap-\(UUID().uuidString)")!)
        try render(timer.view, name: "timer-wheels", settles: true)
        timer.addAlarm(hour: 7, minute: 30, days: [2, 3, 4, 5, 6])
        timer.addAlarm(hour: 22, minute: 15)
        timer.mode = .alarm
        try render(timer.view, name: "timer-alarm", settles: true)
    }

    @Test func sensorsWithLiveReadings() async throws {
        let sensors = SensorsFeature()
        sensors.phase = .foreground
        // It reads every two seconds; under a busy test run, give it time to get there.
        for _ in 0..<60 where sensors.history.count < 4 { try await Task.sleep(for: .milliseconds(500)) }
        #expect(sensors.history.count >= 2, "it reads while its tab is on screen")
        try render(sensors.view, name: "sensors", settles: true)
        try render(sensors.view, name: "sensors-wide", size: CGSize(width: 640, height: 240), settles: true)
        // Six hours of made-up readings for the longer scales, and the legend.
        let end = Date.now
        sensors.seed((0..<1080).map { index in
            var sample = sensors.snapshot
            sample.at = end.addingTimeInterval(Double(index - 1080) * 20)
            sample.chip = 45 + 18 * sin(Double(index) / 60) + Double(index % 7)
            sample.gpuLoad = 0.2 + 0.15 * sin(Double(index) / 30)
            sample.cores = (0..<18).map { 0.05 + 0.1 * Double($0 % 7) }
            sample.memory = MemoryReading(
                total: 24 << 30, used: 15 << 30, compressed: 3 << 30, cached: 7 << 30, swap: 3 << 30, pressure: 1)
            sample.storage = 38 + 6 * sin(Double(index) / 90)
            sample.battery = 31 + 5 * sin(Double(index) / 120)
            return sample
        })
        sensors.range = .hour1
        try render(sensors.view, name: "sensors-hour", size: CGSize(width: 640, height: 240), settles: true)
        sensors.range = .hours6
        sensors.series = .battery
        try render(sensors.view, name: "sensors-six-hours", size: CGSize(width: 640, height: 240), settles: true)
        try render(SensorsView(sensors: sensors, guide: true), name: "sensors-guide", size: CGSize(width: 640, height: 300), settles: true)
        try render(SensorsView(sensors: sensors, guide: true), name: "sensors-guide-narrow", settles: true)
        sensors.series = .chip
        sensors.range = .minutes3
        sensors.show(apps: [
            AppLoad(id: "a", name: "ScreenFlow", path: "/Applications/Safari.app", cpu: 90, gpu: 3, memory: 2_400_000_000),
            AppLoad(id: "b", name: "Claude", path: "/Applications/Safari.app", cpu: 60, gpu: 1.2, memory: 3_100_000_000),
            AppLoad(id: "c", name: "Google Chrome", path: "/Applications/Safari.app", cpu: 40, gpu: 14, memory: 5_200_000_000),
            AppLoad(id: "d", name: "WindowServer", path: nil, cpu: 12, gpu: 22, memory: 900_000_000),
            AppLoad(id: "e", name: "Xcode", path: "/Applications/Safari.app", cpu: 4, gpu: 0.1, memory: 1_700_000_000),
        ])
        try render(SensorsView(sensors: sensors, opened: ["CPU"]), name: "sensors-hardware", size: CGSize(width: 640, height: 300), settles: true)
        try render(SensorsView(sensors: sensors, opened: ["CPU", "GPU", "RAM"]), name: "sensors-hardware-all", size: CGSize(width: 696, height: 400), settles: true)
        try render(SensorsView(sensors: sensors), name: "sensors-closed", size: CGSize(width: 696, height: 400), settles: true)
        try render(SensorsView(sensors: sensors, hovering: 14), name: "sensors-core-hover", size: CGSize(width: 640, height: 300), settles: true)
        sensors.helper = .missing
        try render(sensors.view, name: "sensors-nohelper", size: CGSize(width: 640, height: 240), settles: true)
        sensors.helper = .ready
        sensors.fanMode = .manual
        sensors.manualPercent = 65
        try render(sensors.view, name: "sensors-manual", size: CGSize(width: 640, height: 240), settles: true)
        try render(sensors.view, name: "sensors-manual-narrow", settles: true)
        sensors.phase = .stopped
    }

    /// Without a size, at the default size and again at the smallest, where every tab is tightest.
    /// `settles` draws it once what rises into place on appearing has (without animation, so at once).
    /// `AUDIT_THEME=paper` draws every tab in that theme instead of Black, to check a theme's look.
    private func render(
        _ view: some View, name: String, size: CGSize? = nil, settles: Bool = false,
        theme: Theme = Themes.theme(ProcessInfo.processInfo.environment["AUDIT_THEME"] ?? "black")
    ) throws {
        guard let size else {
            try render(view, name: name, size: self.size, settles: settles, theme: theme)
            // `AUDIT_LARGE=1` also draws every tab at the largest the notch opens, 720 by 480.
            if ProcessInfo.processInfo.environment["AUDIT_LARGE"] != nil {
                try render(view, name: name + "-large", size: Self.large, settles: settles, theme: theme)
            }
            return try render(view, name: name + "-smallest", size: Self.smallest, settles: settles, theme: theme)
        }
        let host = NSHostingView(
            rootView: inNotch(view, size: size, theme: theme).transaction { if settles { $0.animation = nil } })
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: size.width + 32, height: size.height + 32),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        if settles {
            RunLoop.main.run(until: .now + 0.1)
            host.layoutSubtreeIfNeeded()
        }
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0)
        if let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: URL(filePath: directory).appending(path: "\(name).png"))
        }
    }

    /// A made-up album cover: a diagonal gradient, PNG-encoded like real artwork data.
    private static func sampleArtwork() -> Data? {
        let image = NSImage(size: CGSize(width: 600, height: 600), flipped: false) { rect in
            NSGradient(colors: [.systemPurple, .systemOrange])?.draw(in: rect, angle: 45)
            return true
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}

private final class SnapshotMarker {}
