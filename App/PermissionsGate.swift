// SPDX-License-Identifier: MIT
import AVFoundation
import AppKit
import EventKit
import NotchCore
import NotchFeatures
import NotchSurface
import NotchTheme
import Observation
import Security
import Speech
import SwiftUI

/// The look of the windows that carry the app's own name: La Gravisterie's night theme, as in the
/// island, on its dark brown.
enum Gravisterie {
    static let theme = Themes.theme("gravisterie-nuit")
    static let brown = Color(red: 0x16 / 255, green: 0x12 / 255, blue: 0x0f / 255)
    static var ink: Color { theme.color(.ink) }
    static var accent: Color { theme.color(.accent) }
    /// The soft groups of the island's header: rounded, a trace of the sheet and of the ink.
    static let radius: CGFloat = 12
}

/// A soft glass group, as the island lays them over its sheet.
struct SoftGroup: View {
    var radius = Gravisterie.radius

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(Gravisterie.theme.surface.color.color.opacity(0.4))
            .overlay(shape.fill(Gravisterie.ink.opacity(0.06)))
            .overlay(shape.strokeBorder(Gravisterie.ink.opacity(0.09)))
    }
}

/// A soft button, or an accent one for the main action, with press feedback.
struct PressStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        configuration.label
            .themeFont(.body, size: 12, weight: .semibold)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .foregroundStyle(prominent ? Gravisterie.theme.color(.onAccent) : Gravisterie.ink)
            .background {
                if prominent { shape.fill(Gravisterie.accent) } else { SoftGroup(radius: 9) }
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// One thing macOS must let the app do.
enum Permission: Hashable, Identifiable {
    case accessibility, calendar, reminders, camera, microphone, speech, systemAudio, folders
    /// Driving another app with Apple events, by bundle identifier.
    case automation(String, name: String)

    var id: String {
        switch self {
        case .automation(let bundle, _): "automation." + bundle
        default: String(describing: self)
        }
    }

    var title: String {
        switch self {
        case .accessibility: "Accessibilité"
        case .calendar: "Calendrier"
        case .reminders: "Rappels"
        case .camera: "Caméra"
        case .microphone: "Micro"
        case .speech: "Reconnaissance vocale"
        case .systemAudio: "Son du système"
        case .folders: "Dossiers"
        case .automation(_, let name): "Piloter \(name)"
        }
    }

    var reason: String {
        switch self {
        case .accessibility: "Coller depuis le presse-papiers et remplacer l'affichage du volume."
        case .calendar: "Les événements du jour."
        case .reminders: "Tes rappels."
        case .camera: "L'onglet Miroir."
        case .microphone: "Le prompteur qui suit ta voix."
        case .speech: "Le prompteur qui suit tes mots."
        case .systemAudio: "Le volume par app et la forme d'onde."
        case .folders: "Téléchargements, Documents et Bureau."
        case .automation(let bundle, _):
            bundle == "com.apple.Notes" ? "Tes notes Apple." : "Lecture en cours et commandes."
        }
    }

    /// Its list in System Settings › Privacy & Security.
    var pane: String {
        switch self {
        case .accessibility: "Privacy_Accessibility"
        case .calendar: "Privacy_Calendars"
        case .reminders: "Privacy_Reminders"
        case .camera: "Privacy_Camera"
        case .microphone: "Privacy_Microphone"
        case .speech: "Privacy_SpeechRecognition"
        case .systemAudio: "Privacy_ScreenCapture"
        case .folders: "Privacy_FilesAndFolders"
        case .automation: "Privacy_Automation"
        }
    }
}

enum PermissionState: Equatable {
    case granted, missing, denied
}

/// Reads and asks for every permission the tabs that are on need. macOS can't tell about folders, or
/// about an app that isn't running: those are remembered once granted, for this signature only, since
/// macOS forgets them with it.
@MainActor
@Observable
final class PermissionsModel {
    private(set) var items: [Permission] = []
    private(set) var states: [Permission: PermissionState] = [:]
    @ObservationIgnored let preferences: NotchPreferences
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let signature = PermissionsModel.signature()

    init(preferences: NotchPreferences) {
        self.preferences = preferences
    }

    var allGranted: Bool { !items.isEmpty && items.allSatisfy { states[$0] == .granted } }
    var missingCount: Int { items.count { states[$0] != .granted } }

    private func needed() -> [Permission] {
        let on = { self.preferences.isEnabled($0) }
        var list: [Permission] = [.accessibility]
        if on(.calendar) { list.append(.calendar) }
        if on(.tasks) { list.append(.reminders) }
        if on(.mirror) { list.append(.camera) }
        if on(.prompter) { list += [.microphone, .speech] }
        #if !APP_STORE
            if on(.sound) || on(.media) { list.append(.systemAudio) }
        #endif
        if on(.downloads) || on(.shelf) { list.append(.folders) }
        var apps: [(String, String)] = []
        if on(.media) {
            apps += [
                ("com.apple.Music", "Musique"), ("com.spotify.client", "Spotify"), ("com.apple.Safari", "Safari"),
                ("com.google.Chrome", "Chrome"),
            ]
        }
        if on(.notes) { apps.append(("com.apple.Notes", "Notes")) }
        list += apps.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.0) != nil }
            .map { .automation($0.0, name: $0.1) }
        return list
    }

    /// Looks again, without ever showing a prompt.
    func refresh() async {
        let list = needed()
        var read: [Permission: PermissionState] = [:]
        for item in list { read[item] = await state(of: item) }
        if items != list { items = list }
        if states != read { states = read }
    }

    private func state(of permission: Permission) async -> PermissionState {
        switch permission {
        case .accessibility: return VolumeKeyTap.isTrusted ? .granted : .missing
        case .calendar: return Self.confirmed(Self.event(.event), "kTCCServiceCalendar")
        case .reminders: return Self.confirmed(Self.event(.reminder), "kTCCServiceReminders")
        case .camera: return Self.confirmed(Self.capture(.video), "kTCCServiceCamera")
        case .microphone: return Self.confirmed(Self.capture(.audio), "kTCCServiceMicrophone")
        case .speech:
            let state: PermissionState =
                switch SFSpeechRecognizer.authorizationStatus() {
                case .authorized: .granted
                case .notDetermined: .missing
                default: .denied
                }
            return Self.confirmed(state, "kTCCServiceSpeechRecognition")
        case .systemAudio:
            #if APP_STORE
                return .granted
            #else
                return TCC.state("kTCCServiceAudioCapture") ?? .granted
            #endif
        case .folders: return remembered(permission) ? .granted : .missing
        case .automation(let bundle, _):
            guard let pid = Self.pid(of: bundle) else { return remembered(permission) ? .granted : .missing }
            let state = await Self.automation(pid: pid, ask: false)
            if let state { remember(permission, state == .granted) }
            return state ?? (remembered(permission) ? .granted : .missing)
        }
    }

    /// Shows macOS's prompt, or its list in System Settings when macOS won't ask a second time.
    func request(_ permission: Permission) async {
        if states[permission] == .denied { return openSettings(permission) }
        switch permission {
        case .accessibility:
            // An entry left by an earlier build still shows as on in System Settings, but no longer
            // matches this one: remove it, so macOS lists the app afresh.
            await Self.forgetAccessibility()
            VolumeKeyTap.requestTrust()
        case .calendar:
            _ = try? await EKEventStore().requestFullAccessToEvents()
        case .reminders:
            _ = try? await EKEventStore().requestFullAccessToReminders()
        case .camera:
            _ = await AVCaptureDevice.requestAccess(for: .video)
        case .microphone:
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .speech:
            await Self.requestSpeech()
        case .systemAudio:
            #if !APP_STORE
                await TCC.request("kTCCServiceAudioCapture")
            #endif
        case .folders:
            remember(permission, await Self.readFolders())
            if !remembered(permission) { openSettings(permission) }
        case .automation(let bundle, _):
            // macOS only asks about an app that is running.
            if Self.pid(of: bundle) == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = false
                configuration.hides = true
                _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                try? await Task.sleep(for: .seconds(1))
            }
            if let pid = Self.pid(of: bundle) {
                let state = await Self.automation(pid: pid, ask: true)
                remember(permission, state == .granted)
                if state == .denied { openSettings(permission) }
            }
        }
        await refresh()
    }

    func openSettings(_ permission: Permission) {
        let url = "x-apple.systempreferences:com.apple.preference.security?\(permission.pane)"
        NSWorkspace.shared.open(URL(string: url)!)
    }

    // MARK: Memory

    private func remembered(_ permission: Permission) -> Bool {
        let stored = defaults.dictionary(forKey: "permissions.granted") as? [String: String]
        return stored?[permission.id] == signature
    }

    private func remember(_ permission: Permission, _ granted: Bool) {
        var stored = defaults.dictionary(forKey: "permissions.granted") as? [String: String] ?? [:]
        let value = granted ? signature : nil
        guard stored[permission.id] != value else { return }
        stored[permission.id] = value
        defaults.set(stored, forKey: "permissions.granted")
    }

    /// What macOS ties permissions to: this build alone when it is ad-hoc signed, every build signed
    /// by the same certificate otherwise.
    private static func signature() -> String {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var requirement: SecRequirement?
        var text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
            SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement,
            SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text
        else { return "unsigned" }
        return text as String
    }

    // MARK: Readers

    /// The frameworks keep the answer they had at launch; macOS's privacy service has today's.
    private static func confirmed(_ state: PermissionState, _ service: String) -> PermissionState {
        #if !APP_STORE
            if state != .granted, TCC.state(service) == .granted { return .granted }
        #endif
        return state
    }

    private nonisolated static func forgetAccessibility() async {
        guard let bundle = Bundle.main.bundleIdentifier else { return }
        await Task.detached {
            let reset = Process()
            reset.executableURL = URL(filePath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "Accessibility", bundle]
            guard (try? reset.run()) != nil else { return }
            reset.waitUntilExit()
        }.value
    }

    private static func event(_ type: EKEntityType) -> PermissionState {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: .granted
        case .notDetermined: .missing
        default: .denied
        }
    }

    private static func capture(_ type: AVMediaType) -> PermissionState {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: .granted
        case .notDetermined: .missing
        default: .denied
        }
    }

    private static func pid(of bundle: String) -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.processIdentifier
    }

    /// Nil when macOS can't answer. By process, and off the main thread: the prompt waits.
    private nonisolated static func automation(pid: pid_t, ask: Bool) async -> PermissionState? {
        await Task.detached(priority: .userInitiated) { () -> PermissionState? in
            let descriptor = NSAppleEventDescriptor(processIdentifier: pid)
            guard let target = descriptor.aeDesc else { return nil }
            let status = withExtendedLifetime(descriptor) {
                AEDeterminePermissionToAutomateTarget(target, AEEventClass(kAECoreSuite), AEEventID(kAEGetData), ask)
            }
            switch status {
            case 0: return .granted
            case -1744: return .missing
            case -1743: return .denied
            default: return nil
            }
        }.value
    }

    private nonisolated static func requestSpeech() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            SFSpeechRecognizer.requestAuthorization { _ in done.resume() }
        }
    }

    /// Reading each folder is what makes macOS ask.
    private nonisolated static func readFolders() async -> Bool {
        await Task.detached(priority: .userInitiated) {
            let folders: [FileManager.SearchPathDirectory] = [
                .downloadsDirectory, .documentDirectory, .desktopDirectory,
            ]
            var readable = true
            for folder in folders {
                let url = FileManager.default.urls(for: folder, in: .userDomainMask)[0]
                if (try? FileManager.default.contentsOfDirectory(atPath: url.path)) == nil { readable = false }
            }
            return readable
        }.value
    }
}

#if !APP_STORE
    /// The private calls of macOS's privacy service: its live answer, and the only way to ask for the
    /// system's sound ahead of time. If they go away, the frameworks' answers stand alone and the
    /// sound is asked for when the Sound tab first needs it.
    private enum TCC {
        private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
        private typealias Request = @convention(c) (CFString, CFDictionary?, @convention(block) (Bool) -> Void) -> Void

        private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
            guard let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
            else { return nil }
            return dlsym(handle, name)
        }

        /// Nil when the call is gone.
        static func state(_ service: String) -> PermissionState? {
            guard let pointer = symbol("TCCAccessPreflight") else { return nil }
            switch unsafeBitCast(pointer, to: Preflight.self)(service as CFString, nil) {
            case 0: return .granted
            case 1: return .denied
            default: return .missing
            }
        }

        nonisolated static func request(_ service: String) async {
            guard let pointer = symbol("TCCAccessRequest") else { return }
            let ask = unsafeBitCast(pointer, to: Request.self)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let answer: @convention(block) @Sendable (Bool) -> Void = { _ in done.resume() }
                ask(service as CFString, nil, answer)
            }
        }
    }
#endif

/// The window that stands before the app until macOS has granted everything. It can't be closed:
/// only entering or quitting leaves it.
@MainActor
final class PermissionsWindowController {
    let model: PermissionsModel
    private var window: NSWindow?
    private var poll: Task<Void, Never>?
    private var onEnter: (() -> Void)?

    init(model: PermissionsModel) {
        self.model = model
    }

    var isShown: Bool { window?.isVisible == true }

    /// Shows the list. With `onEnter` it is the gate at launch; without, a check opened from Settings.
    func show(onEnter: (() -> Void)? = nil) {
        self.onEnter = onEnter
        let gate = onEnter != nil
        let view = PermissionsView(model: model, gate: gate) { [weak self] in self?.enter() }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = gate ? [.titled, .fullSizeContentView] : [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Autorisations"
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear  // the glass sheet draws all of it
        window.isReleasedWhenClosed = false
        window.center()
        let previous = self.window
        self.window = window
        DockPresence.show(window)
        previous?.close()
        poll?.cancel()
        poll = Task { [weak self] in
            while !Task.isCancelled, let self, self.isShown {
                await self.model.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func bringForward() {
        if let window { DockPresence.show(window) }
    }

    private func enter() {
        poll?.cancel()
        window?.close()
        window = nil
        let enter = onEnter
        onEnter = nil
        enter?()
    }
}

private struct PermissionsView: View {
    let model: PermissionsModel
    let gate: Bool
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Autorisations").themeFont(.display, size: 22, weight: .bold)
                    Text(gate ? "À accorder avant d'entrer dans Gravisterie Island." : "L'état de chaque autorisation.")
                        .themeFont(.body, size: 12)
                        .foregroundStyle(.themeSecondary)
                }
            }
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(model.items) { row($0) }
                }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            Text(
                "Accessibilité cochée dans les Réglages Système mais en attente ici ? « Autoriser » retire l'ancienne entrée et la redemande : coche-la à nouveau."
            )
            .themeFont(.body, size: 11)
            .foregroundStyle(.themeTertiary)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if gate {
                    Button("Quitter") { NSApp.terminate(nil) }.buttonStyle(PressStyle())
                    Button("Relancer", action: AppDelegate.relaunch).buttonStyle(PressStyle())
                }
                Spacer()
                if model.missingCount > 0 {
                    Text("\(model.missingCount) en attente")
                        .themeFont(.mono, size: 11)
                        .foregroundStyle(.themeSecondary)
                }
                Button(gate ? "Entrer" : "Fermer", action: done)
                    .buttonStyle(PressStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(gate && !model.allGranted)
                    .opacity(gate && !model.allGranted ? 0.35 : 1)
            }
        }
        .padding(22)
        .padding(.top, 4)
        .frame(width: 520, height: 660)
        .foregroundStyle(.themeInk)
        .background {
            GlassSheet(theme: Gravisterie.theme, veil: model.preferences.glassVeil, solid: Gravisterie.brown)
        }
        .environment(\.theme, Gravisterie.theme)
        .preferredColorScheme(.dark)
    }

    private func row(_ permission: Permission) -> some View {
        let granted = model.states[permission] == .granted
        let denied = model.states[permission] == .denied
        return HStack(spacing: 10) {
            Circle()
                .fill(granted ? Gravisterie.accent : .clear)
                .overlay(Circle().strokeBorder(Gravisterie.accent, lineWidth: 1.5))
                .frame(width: 10, height: 10)
                .accessibilityLabel(granted ? "Accordée" : "En attente")
            VStack(alignment: .leading, spacing: 1) {
                Text(permission.title).themeFont(.body, size: 13, weight: .semibold)
                Text(permission.reason).themeFont(.body, size: 11).foregroundStyle(.themeSecondary)
            }
            Spacer(minLength: 8)
            if granted {
                Text("OK").themeFont(.mono, size: 11).foregroundStyle(.themeTertiary)
            } else {
                Button(denied ? "Ouvrir les réglages" : "Autoriser") {
                    Task { await model.request(permission) }
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 46)
        .background(SoftGroup())
    }
}

/// The app lives without a Dock icon; while one of its windows is open it takes one, so the window
/// can be found again behind System Settings.
@MainActor
enum DockPresence {
    private static var open: [NSWindow: NSObjectProtocol] = [:]

    static func show(_ window: NSWindow) {
        if open[window] == nil {
            open[window] = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { notification in
                guard let window = notification.object as? NSWindow else { return }
                MainActor.assumeIsolated { closed(window) }
            }
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    /// Brings every open window back, as a click on the Dock icon should.
    static func bringForward() {
        NSApp.activate()
        for window in open.keys { window.makeKeyAndOrderFront(nil) }
    }

    private static func closed(_ window: NSWindow) {
        if let observer = open.removeValue(forKey: window) { NotificationCenter.default.removeObserver(observer) }
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}
