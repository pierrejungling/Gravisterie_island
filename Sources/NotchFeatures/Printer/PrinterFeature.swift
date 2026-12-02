// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import Observation
import SwiftUI

/// The 3D printer, followed through the user's Bambu Lab account, so it works away from home too.
/// Read only: nothing here pauses, stops, or changes a print.
@MainActor
@Observable
public final class PrinterFeature: NotchFeature {
    public let id = FeatureID.printer
    public var phase: FeaturePhase = .stopped {
        didSet {
            if (phase == .stopped) != (oldValue == .stopped) { phase == .stopped ? stop() : start() }
            updateCamera()
        }
    }

    enum SignIn: Equatable {
        case email, code
    }

    enum Line: Equatable {
        case connecting, live, retrying
    }

    private(set) var account: BambuSession?
    private(set) var step = SignIn.email
    var email = ""
    var code = ""
    private(set) var working = false
    private(set) var problem: String?
    private(set) var devices: [BambuDevice] = []
    private(set) var device: BambuDevice?
    private(set) var status = PrinterStatus()
    private(set) var line = Line.connecting
    private(set) var cover: NSImage?
    /// The big picture shows the camera, else the model being printed.
    var showsCamera: Bool {
        didSet {
            defaults.set(showsCamera, forKey: Self.cameraKey)
            updateCamera()
        }
    }
    let camera = PrinterCamera()
    /// A one-time activity: a print starting, pausing, ending.
    @ObservationIgnored public var onActivity: ((Activity) -> Void)?
    /// What the closed notch keeps showing while a job runs.
    @ObservationIgnored public var onOngoing: ((Activity?) -> Void)?

    @ObservationIgnored private let cloud = BambuCloud()
    @ObservationIgnored private let sessions: BambuSessionStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let link = PrinterLink()
    @ObservationIgnored private var connecting: Task<Void, Never>?
    @ObservationIgnored private var fetchingCover: Task<Void, Never>?
    @ObservationIgnored private var coverFile: String?
    @ObservationIgnored private var shown: Activity?
    /// When a job was seen to end: its result stays in the closed notch for a while, as on the iPhone.
    @ObservationIgnored private var endedAt: Date?
    @ObservationIgnored private var lingering: Task<Void, Never>?
    /// A job that was running when the island stopped watching, such as with the screen locked.
    @ObservationIgnored private var interrupted: String?
    /// How long a finished or failed print stays in the closed notch, in minutes; 0 for not at all.
    /// A new print takes its place at once.
    var lingerMinutes: Int {
        didSet {
            defaults.set(lingerMinutes, forKey: Self.lingerKey)
            scheduleRemoval()
        }
    }
    static let lingerChoices = [0, 2, 5, 10, 15]
    private static let lingerKey = "printer.lingerMinutes"
    @ObservationIgnored private var loggedStage: PrinterStatus.Stage?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var failures = 0
    private static let deviceKey = "printer.device"
    private static let cameraKey = "printer.showsCamera"

    public convenience init() { self.init(sessions: .keychain, defaults: .standard) }

    init(sessions: BambuSessionStore, defaults: UserDefaults) {
        self.sessions = sessions
        self.defaults = defaults
        showsCamera = defaults.bool(forKey: Self.cameraKey)
        lingerMinutes = defaults.object(forKey: Self.lingerKey) as? Int ?? 5
    }

    public var view: some View { PrinterView(printer: self) }

    /// Bambu Studio, the app the prints are prepared in.
    static let studioBundleID = "com.bambulab.bambu-studio"

    var studioURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.studioBundleID)
    }

    var studioInstalled: Bool { studioURL != nil }

    /// Brings Bambu Studio forward, starting it if it isn't running.
    func openStudio() {
        guard let url = studioURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    public var settingsView: some View { PrinterSettings(printer: self) }

    private var lingers: Bool {
        endedAt.map { Date.now.timeIntervalSince($0) < Double(lingerMinutes) * 60 } ?? false
    }

    /// Takes a finished print off the closed notch when its time is up.
    private func scheduleRemoval() {
        lingering?.cancel()
        updateOngoing()
        guard let endedAt else { return }
        let left = Double(lingerMinutes) * 60 - Date.now.timeIntervalSince(endedAt)
        guard left > 0 else { return }
        lingering = Task { [weak self] in
            try? await Task.sleep(for: .seconds(left))
            guard !Task.isCancelled else { return }
            self?.updateOngoing()
        }
    }

    private func start() {
        if !loaded {
            loaded = true
            account = sessions.load()
        }
        failures = 0
        connect()
    }

    private func stop() {
        connecting?.cancel()
        link.close()
        line = .connecting
        if status.stage.isBusy { interrupted = status.file }
        status = PrinterStatus()  // what was true before sleeping may not be now
        updateOngoing()
    }

    // MARK: Signing in

    func requestCode() {
        let email = email.trimmingCharacters(in: .whitespaces)
        guard email.contains("@"), !working else { return }
        attempt { [cloud] in
            try await cloud.sendCode(to: email)
        } then: { printer, _ in
            printer.code = ""
            printer.step = .code
        }
    }

    func signIn() {
        let email = email.trimmingCharacters(in: .whitespaces)
        let code = code.trimmingCharacters(in: .whitespaces)
        guard !code.isEmpty, !working else { return }
        attempt { [cloud] in
            try await cloud.signIn(email: email, code: code)
        } then: { printer, account in
            printer.sessions.save(account)
            printer.account = account
            printer.code = ""
            printer.step = .email
            printer.connect()
        }
    }

    func back() {
        step = .email
        problem = nil
    }

    private func attempt<T: Sendable>(
        _ work: @escaping @Sendable () async throws -> T, then: @escaping @MainActor (PrinterFeature, T) -> Void
    ) {
        working = true
        problem = nil
        Task {
            do {
                let result = try await work()
                then(self, result)
            } catch {
                problem = (error as? BambuError)?.message ?? "Impossible de joindre Bambu Lab. Vérifie ta connexion."
            }
            working = false
        }
    }

    func signOut(because reason: String? = nil) {
        connecting?.cancel()
        link.close()
        camera.stop()
        if let serial = device?.id { UserDefaults.standard.removeObject(forKey: "printer.camera.certificate.\(serial)") }
        sessions.save(nil)
        account = nil
        devices = []
        device = nil
        status = PrinterStatus()
        cover = nil
        coverFile = nil
        step = .email
        problem = reason
        updateOngoing()
    }

    // MARK: Following the printer

    func choose(_ chosen: BambuDevice) {
        camera.stop()
        defaults.set(chosen.id, forKey: Self.deviceKey)
        status = PrinterStatus()
        cover = nil
        coverFile = nil
        connect()
    }

    /// The camera runs only while its picture is on screen.
    private func updateCamera() {
        guard phase == .foreground, showsCamera else { return camera.stop() }
        guard let device, let code = device.accessCode, let url = status.camera else {
            // What's missing, never the values.
            Log.features.notice(
                "Camera waiting: code \(self.device?.accessCode != nil, privacy: .public), address \(self.status.cameraAddress.map { $0 == "disable" ? "disable" : "given" } ?? "none", privacy: .public), ip \(self.status.localIP != nil, privacy: .public)"
            )
            return camera.stop()
        }
        Log.features.notice(
            "Camera starting, address from \(self.status.cameraAddress.flatMap(RTSP.localCamera) != nil ? "report" : "ip", privacy: .public)"
        )
        camera.start(url: url, code: code, serial: device.id)
    }

    /// Reads the account's printers, then follows one.
    private func connect(after delay: Duration = .zero) {
        connecting?.cancel()
        link.close()
        guard phase != .stopped, let account else { return }
        connecting = Task { [weak self, cloud] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            do {
                let found = try await cloud.devices(account)
                guard !Task.isCancelled, let self else { return }
                devices = found
                let kept = defaults.string(forKey: Self.deviceKey)
                device = found.first { $0.id == kept } ?? found.first { $0.online } ?? found.first
                guard let device else {
                    problem = "Aucune imprimante sur ce compte."
                    return
                }
                problem = nil
                link.open(account, device: device.id) { [weak self] in self?.take($0) }
            } catch BambuError.signedOut {
                self?.signOut(because: BambuError.signedOut.message)
            } catch {
                guard !Task.isCancelled else { return }
                self?.retry()
            }
        }
    }

    /// Waits longer after each failure, up to five minutes.
    private func retry() {
        failures += 1
        line = .retrying
        updateOngoing()
        connect(after: .seconds(min(5 * (1 << min(failures - 1, 6)), 300)))
    }

    private func take(_ event: PrinterLink.Event) {
        switch event {
        case .up:
            line = .live
            // Back after a lost line: the pill returns now, even if the printer says nothing new.
            updateOngoing()
        case .report(let data):
            failures = 0
            receive(data)
        case .refused:
            signOut(because: BambuError.signedOut.message)
        case .down:
            retry()
        }
    }

    func receive(_ data: Data) {
        var next = status
        guard next.apply(data), next != status else { return }
        let old = status
        status = next
        if let news = next.announcement(since: old.stage) { onActivity?(news) }
        if next.stage != old.stage, next.stage != .unknown {
            let over = next.stage == .finished || next.stage == .failed
            // Seen to end, whether it was being watched all along or ended while nobody was.
            let seen = old.stage.isBusy || old.stage == .unknown && !next.file.isEmpty && interrupted == next.file
            endedAt = over && seen ? .now : nil
            interrupted = nil
            scheduleRemoval()
        }
        if next.camera != old.camera { updateCamera() }
        // A new job has a new picture; the cloud may take a moment to have it.
        if !next.file.isEmpty, next.file != coverFile { fetchCover(for: next.file) }
        updateOngoing()
    }

    private func fetchCover(for file: String) {
        coverFile = file
        cover = nil
        fetchingCover?.cancel()
        guard let account, let device else { return }
        fetchingCover = Task { [weak self, cloud] in
            let data = await cloud.cover(of: device.id, account)
            guard !Task.isCancelled, let self, coverFile == file, let data, let image = NSImage(data: data) else {
                return
            }
            cover = image
        }
    }

    private func updateOngoing() {
        let activity = line == .live ? status.ongoing ?? (lingers ? status.pill : nil) : nil
        if (activity == nil) != (shown == nil) || status.stage != loggedStage {
            loggedStage = status.stage
            Log.features.notice(
                "Print stage \(String(describing: self.status.stage), privacy: .public), \(self.status.percent, privacy: .public)%, line \(String(describing: self.line), privacy: .public), pill \(activity != nil, privacy: .public)"
            )
        }
        guard activity != shown else { return }
        shown = activity
        onOngoing?(activity)
    }

    /// For tests and pictures of the tab.
    func show(account: BambuSession, device: BambuDevice, cover: NSImage?) {
        self.account = account
        self.device = device
        devices = [device]
        self.cover = cover
        line = .live
    }
}
