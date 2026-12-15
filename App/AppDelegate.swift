// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import NotchFeatures
import NotchSurface
import NotchTheme
import OSLog
import SwiftUI

#if !APP_STORE
    import NotchMixer
    import NotchTransfer
    import NotchUsage
#endif

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    #if APP_STORE
        // The App Sandbox can't read other tools' sign-ins or add hooks to their settings, so the App
        // Store edition has no AI Usage or Agents. Sharing with Android, and the Sound tab's per-app
        // volume (process taps, and a private call to tell whose helper plays), ship in the GitHub build.
        private let preferences = NotchPreferences(unavailable: [.usage, .agents, .sound])
    #else
        private let preferences = NotchPreferences()
        private let usage = UsageFeature()
        private let agents = AgentsFeature()
        /// Quick Share with Android phones, part of the shelf.
        private let transfer = TransferFeature()
        /// The Sound tab: devices, and every app's volume.
        private let mixer = Mixer()
    #endif
    private let media = MediaFeature()
    private let shelf = ShelfFeature()
    private let clipboard = ClipboardFeature()
    private let calendar: CalendarFeature
    private let tasks: TasksFeature
    private let notes = NotesFeature()
    private let shortcuts = ShortcutsFeature()
    private let timer = TimerFeature()
    private let network = NetworkFeature()
    private let mirror = MirrorFeature()
    private let prompter = PrompterFeature()
    private let respire = RespireFeature()
    private let printer = PrinterFeature()
    private let sensors = SensorsFeature()
    private let downloads = DownloadsFeature()
    /// The system's Dynamic Island, where the built-in screen of a recent MacBook Pro has one.
    private let liveActivities = LiveActivityBridge()
    private let home = HomeFeature()
    private lazy var features = FeatureHost(featureList)
    // System live activities, which belong to no tab.
    private let volume = VolumeMonitor()
    private let battery = BatteryMonitor()
    private let accessories = AccessoryMonitor()
    private let volumeKeys = VolumeKeyTap()
    /// Opens and closes the notch from any app.
    private let notchKey = HotKey()
    /// Escape, only while a notch the shortcut opened is still open.
    private let escapeKey = HotKey()
    /// Starts a new note from any app, while Notes has it on.
    private let quickNoteKey = HotKey()
    /// Opens the Clipboard tab from any app, ready to search.
    private let clipboardKey = HotKey()
    /// Pauses and resumes the prompter from any app, while a script is up.
    private let prompterKey = HotKey()

    override init() {
        let eventStore = EventStore()  // shared, and only created when Calendar or Tasks first needs it
        calendar = CalendarFeature(eventStore: eventStore)
        tasks = TasksFeature(eventStore: eventStore)
        super.init()
    }
    private var coordinator: PanelCoordinator?
    /// Show in Notch messages that arrived while launching, before there was a notch to show them.
    private var pendingMessages: [Activity] = []
    private var statusItem: StatusItemController?
    private let updater = Updater()
    private let terminationSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    private lazy var permissions = PermissionsWindowController(model: PermissionsModel(preferences: preferences))
    private lazy var settings = SettingsWindowController(
        preferences: preferences,
        updater: updater,
        notchKey: notchKey,
        clipboardKey: clipboardKey,
        previewAnimation: { [weak self] in self?.coordinator?.previewAnimation() },
        showPermissions: { [weak self] in self?.permissions.show() },
        featureSettings: { [unowned self] in self.settingsView(for: $0) })

    private var featureList: [any NotchFeature] {
        #if APP_STORE
            [home, media, shelf, clipboard, calendar, tasks, notes, shortcuts, timer, network, mirror, prompter]
        #else
            [
                home, media, shelf, clipboard, calendar, tasks, notes, shortcuts, timer, network, mirror, prompter,
                usage, agents, respire, printer, sensors, downloads,
            ]
        #endif
    }

    private func tabView(for feature: FeatureID) -> AnyView {
        switch feature {
        case .home:
            #if APP_STORE
                let usage: AnyView? = nil
            #else
                let usage: AnyView? = preferences.isEnabled(.usage) ? AnyView(self.usage.homeView) : nil
            #endif
            return AnyView(
                HomeView(
                    home: home, media: media, calendar: calendar, tasks: tasks, timer: timer, prompter: prompter,
                    notes: notes, clipboard: clipboard, shortcuts: shortcuts, network: network, sensors: sensors,
                    printer: printer, usage: usage,
                    tabs: Set(preferences.tabs)
                ) { [weak self] tab in
                    self?.coordinator?.open(tab)
                })
        case .media: return AnyView(media.view)
        case .sound:
            #if APP_STORE
                return AnyView(EmptyView())
            #else
                return AnyView(SoundView(mixer: mixer))
            #endif
        case .shelf:
            #if APP_STORE
                return AnyView(shelf.view)
            #else
                return AnyView(transfer.shelfView(AnyView(shelf.view)))
            #endif
        case .clipboard: return AnyView(clipboard.view)
        case .calendar: return AnyView(calendar.view)
        case .tasks: return AnyView(tasks.view)
        case .notes: return AnyView(notes.view)
        case .shortcuts: return AnyView(shortcuts.view)
        case .timer: return AnyView(timer.view)
        case .network: return AnyView(network.view)
        case .mirror: return AnyView(mirror.view)
        case .respire: return AnyView(respire.view)
        case .printer: return AnyView(printer.view)
        case .sensors: return AnyView(sensors.view)
        case .downloads: return AnyView(downloads.view)
        case .prompter: return AnyView(prompter.view)
        case .usage:
            #if APP_STORE
                return AnyView(EmptyView())
            #else
                return AnyView(usage.view)
            #endif
        case .agents:
            #if APP_STORE
                return AnyView(EmptyView())
            #else
                return AnyView(agents.view)
            #endif
        }
    }

    /// Each tab's own settings, as the sections of its Settings page.
    private func settingsView(for feature: FeatureID) -> AnyView? {
        switch feature {
        case .media: return section(media.settingsView)
        case .sound:
            #if APP_STORE
                return nil
            #else
                return section(mixer.settingsView)
            #endif
        case .shelf:
            #if APP_STORE
                return section(shelf.settingsView)
            #else
                return AnyView(
                    Group {
                        Section { shelf.settingsView }
                        Section("Android") { transfer.settingsView }
                    })
            #endif
        case .clipboard: return section(clipboard.settingsView)
        case .calendar: return section(calendar.settingsView)
        case .tasks: return section(tasks.settingsView)
        case .shortcuts: return section(shortcuts.settingsView)
        case .notes: return section(notes.settingsView)
        case .network: return section(network.settingsView)
        case .prompter: return section(prompter.settingsView)
        case .printer: return section(printer.settingsView)
        case .home, .timer, .mirror, .respire, .sensors, .downloads: return nil
        case .usage:
            #if APP_STORE
                return nil
            #else
                return AnyView(usage.settingsView)  // sections of its own
            #endif
        case .agents:
            #if APP_STORE
                return nil
            #else
                return section(agents.settingsView)
            #endif
        }
    }

    private func section(_ rows: some View) -> AnyView { AnyView(Section { rows }) }

    /// The app starts once macOS has granted everything its tabs need; until then, only the list of
    /// what is missing shows. `defaults write be.gravisterie.island permissions.skipGate -bool true`
    /// gets past it if a permission can't be granted.
    func applicationDidFinishLaunching(_ notification: Notification) {
        Themes.registerFonts()  // before the notch first draws in a theme's font
        // `make install` and others stop the app with a signal: quit properly, so the logo and every
        // app's volume go back to macOS.
        signal(SIGTERM, SIG_IGN)
        terminationSignal.setEventHandler { NSApp.terminate(nil) }
        terminationSignal.resume()
        // The logo needs no permission: it breathes while the others are still being granted.
        respire.isEnabled = preferences.isEnabled(.respire)
        if UserDefaults.standard.bool(forKey: "permissions.skipGate") { return start() }
        Task {
            await permissions.model.refresh()
            if permissions.model.allGranted {
                start()
            } else {
                permissions.show { self.start() }
            }
        }
    }

    /// Opening the app again while it waits for permissions brings their window back in front.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if coordinator == nil { permissions.bringForward() } else { DockPresence.bringForward() }
        return false
    }

    /// Quits, then opens the app again once this process is gone.
    static func relaunch() {
        let waiter = Process()
        waiter.executableURL = URL(filePath: "/bin/sh")
        waiter.arguments = [
            "-c", #"while kill -0 "$0" 2>/dev/null; do sleep 0.2; done; open "$1""#,
            String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath,
        ]
        guard (try? waiter.run()) != nil else { return }
        NSApp.terminate(nil)
    }

    private func start() {
        let content = NotchContent(
            tab: { [unowned self] in self.tabView(for: $0) },
            dropFiles: { [preferences, shelf] urls in preferences.isEnabled(.shelf) && shelf.add(urls) },
            openSettings: { [weak self] in self?.settings.show() })
        let coordinator = PanelCoordinator(preferences: preferences, content: content)
        coordinator.onPresentationsChange = { [weak self] presentations in
            guard let self else { return }
            features.update(presentations: presentations, enabled: Set(preferences.tabs))
            keepWatchingForAwake()
            #if !APP_STORE
                transfer.notchChanged(presentations, shelfEnabled: preferences.isEnabled(.shelf))
            #endif
            if !presentations.contains(where: { $0.openTab != nil }) { escapeKey.shortcut = nil }
        }
        notchKey.onPress = { [weak self, weak coordinator] in
            guard let self, coordinator?.toggleNotch() == true else { return }
            escapeKey.shortcut = .escape
        }
        escapeKey.onPress = { [weak coordinator] in coordinator?.dismissAll() }
        clipboardKey.onPress = { [weak self, weak coordinator] in
            guard let self, coordinator?.toggle(.clipboard) == true else { return }
            clipboard.wantsSearch = true
        }
        clipboard.onPicked = { [weak coordinator] in coordinator?.dismissAll() }
        clipboard.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        media.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        media.onOngoing = { [weak coordinator] in coordinator?.setOngoing($0, for: .media) }
        printer.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        printer.onOngoing = { [weak coordinator] in coordinator?.setOngoing($0, for: .printer) }
        downloads.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        downloads.onOngoing = { [weak coordinator, weak timer] in
            coordinator?.setOngoing($0, for: .downloads)
            timer?.report(.downloads, busy: $0 != nil)
        }
        shelf.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        calendar.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        calendar.onOngoing = { [weak coordinator] in coordinator?.setOngoing($0, for: .calendar) }
        // A task clicked in Calendar opens on the Tasks board, or in Reminders while that tab is off.
        calendar.onOpenTask = { [weak self] id in
            guard let self else { return }
            guard preferences.isEnabled(.tasks), let coordinator = self.coordinator else {
                return calendar.openRemindersApp()
            }
            tasks.reveal(id)
            coordinator.open(.tasks)
        }
        timer.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        timer.onOngoing = { [weak coordinator] in coordinator?.setOngoing($0, for: .timer) }
        timer.onAutoChange = { [weak self] in self?.keepWatchingForAwake() }
        network.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        network.onOngoing = { [weak coordinator] in coordinator?.setOngoing($0, for: .network) }
        shortcuts.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        tasks.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        prompter.onOngoing = { [weak coordinator] in coordinator?.setOngoing($0, for: .prompter) }
        // A script stays up while you read, wherever the pointer goes.
        prompter.keepOpen = { [weak coordinator] in coordinator?.pin(.prompter) }
        prompterKey.onPress = { [weak self] in self?.togglePrompter() }
        notes.onSendToTasks = { [tasks] in tasks.add($0) }
        quickNoteKey.onPress = { [weak self] in self?.startQuickNote() }
        volume.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        battery.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        accessories.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
        #if !APP_STORE
            usage.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
            usage.openSettings = { [weak self] in self?.settings.show(.feature(.usage)) }
            agents.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
            agents.onOngoing = { [weak coordinator] in coordinator?.setOngoing($0, for: .agents) }
            agents.onBusy = { [weak timer] in timer?.report(.claude, busy: $0) }
            shelf.sendToAndroid = { [transfer] in transfer.send($0) }
            shelf.androidControl = AnyView(transfer.receiveControl)
            transfer.onActivity = { [weak coordinator] in coordinator?.broadcast(.activity($0)) }
            transfer.onOngoing = { [weak coordinator] in coordinator?.setOngoing($0, for: .shelf) }
            transfer.onReceived = { [shelf] in shelf.add($0) }
            // A phone asking to send opens the notch on the shelf, where its request is.
            transfer.onRequest = { [weak coordinator] in coordinator?.open(.shelf) }
            // Hovering the volume in the closed notch opens the Sound tab, where everything else is.
            volume.onActivity = { [weak coordinator, preferences] activity in
                var activity = activity
                if preferences.isEnabled(.sound) { activity.feature = .sound }
                coordinator?.broadcast(.activity(activity))
            }
        #endif
        volumeKeys.onKey = { [volume] key, fine in
            switch key {
            case .up: volume.step(up: true, fine: fine)
            case .down: volume.step(up: false, fine: fine)
            case .mute: volume.toggleMute()
            }
        }
        // On a MacBook's built-in screen with a camera island, the system's island shows the activities.
        coordinator.onOngoingChange = { [liveActivities] in liveActivities.set($0, for: $1) }
        coordinator.onFlash = { [liveActivities] in liveActivities.flash($0) }
        liveActivities.onRefused = { [weak coordinator] in coordinator?.usesSystemIsland = false }
        coordinator.usesSystemIsland = LiveActivityBridge.isSupported
        coordinator.start()
        #if !APP_STORE
            PreferredMicrophone.shared.start()  // whether or not the Sound tab is on
        #endif
        self.coordinator = coordinator
        pendingMessages.forEach(showInNotch)
        pendingMessages = []
        observeContinuously { [weak self] in self?.updateSystemActivities() }
        observeContinuously { [weak self] in
            guard let self else { return }
            notchKey.shortcut = preferences.notchShortcut
            clipboardKey.shortcut = preferences.isEnabled(.clipboard) ? preferences.clipboardShortcut : nil
        }
        // While a script is up: its shortcut, and the notch left out of screen sharing.
        observeContinuously { [weak self, weak coordinator] in
            guard let self else { return }
            let reading = preferences.isEnabled(.prompter) && prompter.isReading
            prompterKey.shortcut = reading ? .prompter : nil
            coordinator?.hidesFromCapture = reading && prompter.hidesFromScreenSharing
        }
        // Accessibility access arrives while running; this is posted when it changes.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))  // trust updates just after the notification
                self?.updateSystemActivities()
            }
        }
        statusItem = StatusItemController(updater: updater) { [weak self] in self?.settings.show($0) }
        observeContinuously { [weak self] in self?.statusItem?.isVisible = self?.preferences.showsMenuBarIcon ?? true }
    }

    /// Show in Notch links from scripts and other apps: ilovenotch://show?title=….
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            // The system island's tap: open the module that raised the activity.
            if url.host == "open", let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "feature" })?.value, let tab = FeatureID(rawValue: raw) {
                coordinator?.open(tab)
                continue
            }
            guard let message = ShowInNotch.activity(from: url) else {
                Log.features.info("Ignored a link: \(url.absoluteString, privacy: .private)")
                continue
            }
            showInNotch(message)
        }
    }

    /// Shows a message from outside ILoveNotch, from a link or the Shortcuts action, as a live
    /// activity.
    func showInNotch(_ message: Activity) {
        guard let coordinator else {
            pendingMessages.append(message)
            return
        }
        coordinator.broadcast(.activity(message))
    }

    /// With the screen asleep the notch stops its tabs, but what keeps the Mac awake must still be
    /// heard: Claude's sessions and the Downloads folder keep their cheap watch while they count.
    private func keepWatchingForAwake() {
        guard timer.autoAwake else { return }
        var watched: [(any NotchFeature, AwakeSource)] = [(downloads, .downloads)]
        #if !APP_STORE
            watched.append((agents, .claude))
        #endif
        for (feature, source) in watched
        where feature.phase == .stopped && preferences.isEnabled(feature.id) && timer.autoSources.contains(source) {
            feature.phase = .background
        }
    }

    /// Siri and Spotlight reach the app through its Shortcuts action. Once they're done, macOS's
    /// App Intents daemon takes it that it opened the app just for them and asks it to quit, even
    /// when the app was already running. Only that request is turned down.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let asker = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value
        guard let asker, asker > 0 else { return .terminateNow }
        var buffer = [CChar](repeating: 0, count: 64)
        let length = proc_name(asker, &buffer, UInt32(buffer.count))
        let name = String(decoding: buffer.prefix(Int(max(length, 0))).map(UInt8.init(bitPattern:)), as: UTF8.self)
        Logger(subsystem: "be.gravisterie.island", category: "app")
            .notice("Quit asked by \(name, privacy: .public) (\(asker))")
        return name == "linkd" ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Stops every feature, including the media helper process and the camera.
        features.update(presentations: [], enabled: [])
        #if !APP_STORE
            transfer.stop()
            mixer.isEnabled = false  // every app back to its own volume
        #endif
        timer.allowSleep()
        respire.isEnabled = false  // the logo back to macOS
        volume.stop()
        battery.stop()
        accessories.stop()
        volumeKeys.stop()
    }

    /// Opens the notch on Notes with a new note, ready to type. The tab gets a moment to come on
    /// screen and load before the note is added and the editor takes the keyboard.
    private func startQuickNote() {
        guard let coordinator, preferences.isEnabled(.notes) else { return }
        coordinator.open(.notes)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self else { return }
            notes.quickCapture()
            self.coordinator?.focusKeyboard()
        }
    }

    /// The prompter's shortcut: pauses the script, or opens the notch on it and carries on.
    private func togglePrompter() {
        if !prompter.isRunning { coordinator?.open(.prompter) }
        prompter.toggle()
    }

    /// Runs each system activity's listener, and the quick note shortcut, only while Settings has it
    /// on. Replacing the volume display needs the volume activity and Accessibility access; without
    /// access the keys keep working as usual until access is granted.
    private func updateSystemActivities() {
        // Keep awake lives in the Timer tab: turning the tab off must not leave the Mac awake unseen.
        if !preferences.isEnabled(.timer) { timer.allowSleep() }
        // What moves while the Network tab is off isn't counted when it comes back.
        network.isEnabled = preferences.isEnabled(.network)
        // The logo breathes whether or not its tab is on screen.
        respire.isEnabled = preferences.isEnabled(.respire)
        #if !APP_STORE
            // Apps keep the volumes set in the Sound tab only while it's on, and Media borrows its
            // outputs and faders for the app that's playing.
            mixer.isEnabled = preferences.isEnabled(.sound)
            media.outputControl =
                preferences.isEnabled(.sound) ? { [mixer] in AnyView(MediaOutputView(mixer: mixer, appID: $0)) } : nil
            media.appSound =
                preferences.isEnabled(.sound)
                ? AppSoundControl(
                    isMuted: { [mixer] in mixer.isMuted($0) }, level: { [mixer] in mixer.level(of: $0) },
                    toggleMute: { [mixer] in mixer.toggleMute($0) },
                    setLevel: { [mixer] in mixer.setLevel($0, of: $1) },
                    needsPermission: { [mixer] in mixer.needsPermission }) : nil
        #endif
        preferences.showsVolume ? volume.start() : volume.stop()
        preferences.showsBattery ? battery.start() : battery.stop()
        preferences.showsAccessoryBattery ? accessories.start() : accessories.stop()
        if preferences.showsVolume, preferences.replacesVolumeDisplay {
            volumeKeys.start()
        } else {
            volumeKeys.stop()
        }
        quickNoteKey.shortcut = notes.quickNoteShortcut && preferences.isEnabled(.notes) ? .newNote : nil
    }
}
