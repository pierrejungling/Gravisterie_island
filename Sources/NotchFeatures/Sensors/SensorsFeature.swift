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
    /// The processor's cores and the graphics chip, from the controller's own sensors.
    public var cpu: Double?
    public var cpuHottest: Double?
    public var gpu: Double?
    public var gpuHottest: Double?
    /// How busy the graphics chip is, from 0 to 1.
    public var gpuLoad: Double?
    public var memory: MemoryReading?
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
            if phase == .stopped { stop() } else if oldValue == .stopped { start() }
            if phase == .foreground, oldValue != .foreground { Task { await refreshHelper() } }
        }
    }

    private(set) var snapshot = SensorSnapshot()
    /// The last readings every two seconds while the tab is on screen, oldest first.
    private(set) var history: [SensorSnapshot] = []
    /// A reading every twenty seconds for the last six hours, kept while the notch is up, so the
    /// longer scales have something to show when the tab opens.
    private(set) var longHistory: [SensorSnapshot] = []
    /// What the graph shows, and how far back.
    var series: SensorKind {
        didSet { defaults.set(series.rawValue, forKey: Self.seriesKey) }
    }
    var range: SensorRange {
        didSet { defaults.set(range.rawValue, forKey: Self.rangeKey) }
    }
    /// Whether this Mac has any sensor to read.
    private(set) var available = true
    /// Every app's load, while the applications page is open; empty until two readings have been made.
    private(set) var appLoads: [AppLoad] = []
    private(set) var appsMeasured = false
    /// Whether the applications page is open, which is what starts reading them.
    var watchesApps = false {
        didSet {
            guard watchesApps != oldValue else { return }
            watchesApps ? startApps() : stopApps()
        }
    }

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
    @ObservationIgnored private let graphics = GPUReader()
    @ObservationIgnored private let memoryReader = MemoryReader()
    @ObservationIgnored private let appReader = AppLoadReader()
    /// The sensors that say the processor's and the graphics chip's temperature, found once.
    @ObservationIgnored private lazy var cpuKeys: [String] = sensorKeys(prefixes: ["Tp", "Te"])
    @ObservationIgnored private lazy var gpuKeys: [String] = sensorKeys(prefixes: ["Tg"])
    @ObservationIgnored private var appTask: Task<Void, Never>?
    /// What each core is, found once.
    let coreKinds = CoreTopology.read()
    @ObservationIgnored private var task: Task<Void, Never>?
    static let capacity = 90
    static let longCapacity = 1080
    static let longInterval: TimeInterval = 20
    private static let seriesKey = "sensors.series"
    private static let rangeKey = "sensors.range"

    public convenience init() { self.init(defaults: .standard) }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        manualPercent = defaults.object(forKey: Self.percentKey) as? Double ?? 60
        series = defaults.string(forKey: Self.seriesKey).flatMap(SensorKind.init(rawValue:)).flatMap { SensorKind.shown.contains($0) ? $0 : nil } ?? .cpu
        range = defaults.string(forKey: Self.rangeKey).flatMap(SensorRange.init(rawValue:)) ?? .minutes3
    }

    public var view: some View { SensorsView(sensors: self) }

    /// Reads every two seconds while the tab is on screen, and every twenty while the notch is up
    /// without it, to keep the longer scales filled; not at all while the notch is stopped.
    private func start() {
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.sample()
                try? await Task.sleep(for: .seconds(self.phase == .foreground ? 2 : Self.longInterval))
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
        if let smc {
            let cpus = cpuKeys.compactMap { smc.value($0) }.filter { $0 > 5 && $0 < 150 }
            if !cpus.isEmpty {
                next.cpu = cpus.reduce(0, +) / Double(cpus.count)
                next.cpuHottest = cpus.max()
            }
            let gpus = gpuKeys.compactMap { smc.value($0) }.filter { $0 > 5 && $0 < 150 }
            if !gpus.isEmpty {
                next.gpu = gpus.reduce(0, +) / Double(gpus.count)
                next.gpuHottest = gpus.max()
            }
        }
        next.gpuLoad = graphics.read().load
        next.memory = memoryReader.read()
        next.storage = temps.first { $0.key.contains("NAND") }?.value
        next.battery = temps["gas gauge battery"] ?? smc?.value("TB0T")
        next.fans = smc?.fans() ?? []
        next.watts = smc?.watts
        next.cores = load.read() ?? snapshot.cores
        available = smc != nil || temperatures != nil
        snapshot = next
        if phase == .foreground {
            history.append(next)
            if history.count > Self.capacity { history.removeFirst(history.count - Self.capacity) }
        }
        if longHistory.last.map({ next.at.timeIntervalSince($0.at) >= Self.longInterval - 1 }) ?? true {
            longHistory.append(next)
            if longHistory.count > Self.longCapacity { longHistory.removeFirst(longHistory.count - Self.longCapacity) }
        }
    }

    /// The keys of `prefixes` that this Mac answers with a plausible temperature.
    private func sensorKeys(prefixes: [String]) -> [String] {
        guard let smc else { return [] }
        return prefixes.flatMap { smc.keys(prefix: $0) }.filter { key in
            smc.value(key).map { $0 > 5 && $0 < 150 } ?? false
        }
    }

    private func startApps() {
        appTask?.cancel()
        appsMeasured = false
        appTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let loads = self.appReader.read() {
                    self.appLoads = loads
                    self.appsMeasured = true
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func stopApps() {
        appTask?.cancel()
        appTask = nil
        appLoads = []
        appsMeasured = false
    }

    /// For snapshots and tests.
    func show(apps: [AppLoad]) {
        appLoads = apps
        appsMeasured = true
    }

    /// Fills the histories, for snapshots and tests.
    func seed(_ samples: [SensorSnapshot]) {
        history = Array(samples.suffix(Self.capacity))
        longHistory = samples
        if let last = samples.last { snapshot = last }
    }

    /// The graph's points: when, and how many degrees, for the chosen sensor and scale.
    func points(now: Date = .now) -> [(at: Date, degrees: Double)] {
        let source = range == .minutes3 ? history : longHistory
        let from = now.addingTimeInterval(-range.duration)
        return source.compactMap { sample in
            guard sample.at >= from, let degrees = series.value(in: sample) else { return nil }
            return (sample.at, degrees)
        }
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
