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
            guard (phase == .stopped) != (oldValue == .stopped) else { return }
            phase == .stopped ? stop() : start()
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
    @ObservationIgnored private var smallCover: Data?
    @ObservationIgnored private var shown: Activity?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var failures = 0
    private static let deviceKey = "printer.device"

    public convenience init() { self.init(sessions: .keychain, defaults: .standard) }

    init(sessions: BambuSessionStore, defaults: UserDefaults) {
        self.sessions = sessions
        self.defaults = defaults
    }

    public var view: some View { PrinterView(printer: self) }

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
        sessions.save(nil)
        account = nil
        devices = []
        device = nil
        status = PrinterStatus()
        cover = nil
        smallCover = nil
        coverFile = nil
        step = .email
        problem = reason
        updateOngoing()
    }

    // MARK: Following the printer

    func choose(_ chosen: BambuDevice) {
        defaults.set(chosen.id, forKey: Self.deviceKey)
        status = PrinterStatus()
        cover = nil
        smallCover = nil
        coverFile = nil
        connect()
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
        if let news = PrinterStatus.news(from: old.stage, to: next.stage) {
            onActivity?(Activity(feature: .printer, symbol: "printer.fill", title: news, duration: .seconds(5)))
        }
        // A new job has a new picture; the cloud may take a moment to have it.
        if !next.file.isEmpty, next.file != coverFile { fetchCover(for: next.file) }
        updateOngoing()
    }

    private func fetchCover(for file: String) {
        coverFile = file
        cover = nil
        smallCover = nil
        fetchingCover?.cancel()
        guard let account, let device else { return }
        fetchingCover = Task { [weak self, cloud] in
            let data = await cloud.cover(of: device.id, account)
            guard !Task.isCancelled, let self, coverFile == file, let data, let image = NSImage(data: data) else {
                return
            }
            cover = image
            smallCover = Self.thumbnail(image)
            updateOngoing()
        }
    }

    private static func thumbnail(_ image: NSImage) -> Data? {
        let small = NSImage(size: NSSize(width: 36, height: 36), flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
        return small.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    }

    private func updateOngoing() {
        let activity = (line == .live ? status.pill : nil).map {
            Activity(feature: .printer, symbol: "printer.fill", title: $0, duration: .seconds(3), artwork: smallCover)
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
