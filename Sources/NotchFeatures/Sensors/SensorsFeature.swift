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

    @ObservationIgnored private let smc = SMCReader()
    @ObservationIgnored private let temperatures = TemperatureReader()
    @ObservationIgnored private let load = CPULoadReader()
    @ObservationIgnored private var task: Task<Void, Never>?
    static let capacity = 90
    static let interval = Duration.seconds(2)

    public init() {}

    public var view: some View { SensorsView(sensors: self) }

    private func start() {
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
}
