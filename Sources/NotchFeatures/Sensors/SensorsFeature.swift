// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import Observation
import SwiftUI

/// Everything one reading says.
public struct SensorSnapshot: Equatable, Sendable {
    /// The chip's dies, average and hottest.
    public var chip: Double?
    public var chipHottest: Double?
    public var storage: Double?
    public var battery: Double?
    public var fans: [FanReading] = []
    public var watts: Double?
    /// Each core's load, and their average, from 0 to 1.
    public var cores: [Double] = []
    public var at = Date.now

    public var processor: Double { cores.isEmpty ? 0 : cores.reduce(0, +) / Double(cores.count) }
}

/// What the Mac's sensors say, read only: temperatures, fans, power and the load of each core. It
/// reads every two seconds while its tab is on screen and not at all otherwise, since nothing here
/// needs to be remembered while nobody looks.
@MainActor
@Observable
public final class SensorsFeature: NotchFeature {
    public let id = FeatureID.sensors
    public var phase: FeaturePhase = .stopped {
        didSet {
            guard (phase == .foreground) != (oldValue == .foreground) else { return }
            phase == .foreground ? start() : stop()
        }
    }

    private(set) var snapshot = SensorSnapshot()
    /// The last readings, oldest first, for the graph.
    private(set) var history: [SensorSnapshot] = []
    /// Whether this Mac has any sensor to read.
    private(set) var available = true

    // MARK: Fan control

    enum Helper: Equatable {
        /// Not asked yet.
        case unknown
        case missing
        /// Installed, but an older program than the app expects.
        case outdated
        case ready
        /// Installing or removing, which waits for the administrator password.
        case working
    }

    enum FanMode: String, Equatable {
        case auto, manual, maximum
    }

    var helper = Helper.unknown
    var fanMode = FanMode.auto
    /// The manual speed, from 0 to 100 % of each fan's range.
    var manualPercent: Double {
        didSet { defaults.set(manualPercent, forKey: Self.percentKey) }
    }
    /// Something to tell the user about the fans: why they went back to automatic, or what failed.
    private(set) var fanNote: String?

    @ObservationIgnored private let client = FanHelperClient()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var applying: Task<Void, Never>?
    private static let percentKey = "sensors.manualPercent"

    @ObservationIgnored private let smc = SMCReader()
    @ObservationIgnored private let temperatures = TemperatureReader()
    @ObservationIgnored private let load = CPULoadReader()
    @ObservationIgnored private var task: Task<Void, Never>?
    static let capacity = 90
    static let interval = Duration.seconds(2)

    public convenience init() { self.init(defaults: .standard) }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        manualPercent = defaults.object(forKey: Self.percentKey) as? Double ?? 60
    }

    public var view: some View { SensorsView(sensors: self) }

    private func start() {
        Task { await refreshHelper() }
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    private func stop() {
        task?.cancel()
        task = nil
    }

    private func sample() {
        var next = SensorSnapshot()
        let temps = temperatures?.read() ?? [:]
        let dies = temps.filter { $0.key.hasPrefix("PMU tdie") }.map(\.value)
        if !dies.isEmpty {
            next.chip = dies.reduce(0, +) / Double(dies.count)
            next.chipHottest = dies.max()
        }
        next.storage = temps.first { $0.key.contains("NAND") }?.value
        next.battery = temps["gas gauge battery"] ?? smc?.value("TB0T")
        next.fans = smc?.fans() ?? []
        next.watts = smc?.watts
        next.cores = load.read() ?? snapshot.cores
        available = smc != nil || temperatures != nil
        snapshot = next
        history.append(next)
        if history.count > Self.capacity { history.removeFirst(history.count - Self.capacity) }
    }

    // MARK: Fan control

    /// Asks the helper how things stand; nil from it means it isn't installed or isn't running.
    func refreshHelper() async {
        guard helper != .working else { return }
        guard let reply = await client.request(.init(cmd: "status")) else {
            helper = .missing
            fanMode = .auto
            return
        }
        helper = reply.version == FanProtocol.version ? .ready : .outdated
        take(reply)
    }

    private func take(_ reply: FanProtocol.Response) {
        switch reply.mode {
        case "manual":
            fanMode = .manual
            if let percent = reply.percent { manualPercent = percent }
        case "max": fanMode = .maximum
        default: fanMode = .auto
        }
        if let why = reply.released {
            fanNote = why == "heat" ? "La puce chauffait trop : les ventilateurs sont revenus en automatique." : "Retour en automatique."
        }
        updateHeartbeat()
    }

    /// While a speed is imposed, say so to the helper every few seconds: if this stops, it gives the
    /// fans back to the system on its own.
    private func updateHeartbeat() {
        heartbeat?.cancel()
        heartbeat = nil
        guard fanMode != .auto else { return }
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self else { return }
                if let reply = await self.client.request(.init(cmd: "status")) {
                    self.take(reply)
                } else {
                    self.helper = .missing
                    self.fanMode = .auto
                    self.updateHeartbeat()
                }
            }
        }
    }

    func chooseAuto() { send(.init(cmd: "auto")) }
    func chooseMaximum() { send(.init(cmd: "max")) }

    func chooseManual() { send(.init(cmd: "set", percent: manualPercent)) }

    /// A new manual speed, applied once the slider stops for a moment.
    func setManual(_ percent: Double) {
        manualPercent = percent
        applying?.cancel()
        applying = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            self?.chooseManual()
        }
    }

    private func send(_ request: FanProtocol.Request) {
        fanNote = nil
        Task {
            guard let reply = await client.request(request) else {
                helper = .missing
                fanMode = .auto
                fanNote = "Le programme de pilotage ne répond pas."
                return
            }
            if !reply.ok { fanNote = reply.message }
            take(reply)
        }
    }

    func installHelper() {
        guard helper != .working else { return }
        helper = .working
        fanNote = nil
        Task {
            let problem = await FanHelperInstaller.install()
            helper = .unknown
            if let problem { fanNote = problem }
            try? await Task.sleep(for: .milliseconds(600))
            await refreshHelper()
        }
    }

    func removeHelper() {
        guard helper != .working else { return }
        helper = .working
        Task {
            _ = await FanHelperInstaller.remove()
            helper = .unknown
            fanMode = .auto
            updateHeartbeat()
            await refreshHelper()
        }
    }
}
