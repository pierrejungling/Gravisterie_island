// SPDX-License-Identifier: MIT
import AppKit
import Darwin
import IOKit.pwr_mgt
import NotchCore

/// Something that can keep the Mac up while it works: Claude at work, a download into the Downloads
/// folder, or an app known for long jobs.
public enum AwakeSource: String, CaseIterable, Sendable, Hashable {
    case claude, downloads, lightburn, qbittorrent

    public var title: String {
        switch self {
        case .claude: "Claude"
        case .downloads: "Téléchargements"
        case .lightburn: "LightBurn"
        case .qbittorrent: "qBittorrent"
        }
    }

    /// What the island says keeps the Mac up.
    public var reason: String {
        switch self {
        case .claude: "Claude travaille"
        case .downloads: "un téléchargement est en cours"
        case .lightburn: "LightBurn travaille"
        case .qbittorrent: "qBittorrent télécharge"
        }
    }

    public var symbol: String {
        switch self {
        case .claude: "sparkle"
        case .downloads: "arrow.down.circle"
        case .lightburn: "flame"
        case .qbittorrent: "arrow.up.arrow.down"
        }
    }

    /// The app whose work is measured, for the sources that are apps.
    var bundleID: String? {
        switch self {
        case .lightburn: "com.LightBurnSoftware.LightBurn"
        case .qbittorrent: "org.qbittorrent.qBittorrent"
        default: nil
        }
    }
}

extension TimerFeature {
    /// Claude or a download, as the island already follows them, says it's at work or done.
    public func report(_ source: AwakeSource, busy: Bool) {
        let was = busySources.contains(source)
        guard was != busy else { return }
        if busy { busySources.insert(source) } else { busySources.remove(source) }
        updateAutoAwake()
    }

    /// The sources at work that are watched.
    public var autoReasons: [AwakeSource] {
        AwakeSource.allCases.filter { autoAwake && autoSources.contains($0) && busySources.contains($0) }
    }

    /// Holds the Mac up while a watched source works; lets it go two minutes after the last stops,
    /// so a pause between two jobs doesn't put it to sleep.
    func updateAutoAwake() {
        watchApps()
        // Turned off: the Mac may sleep now, without the grace.
        guard autoAwake else {
            autoRelease?.cancel()
            if autoHolds || autoAssertion != 0 { releaseAuto() }
            return
        }
        let reasons = autoReasons
        if !reasons.isEmpty {
            autoRelease?.cancel()
            autoRelease = nil
            holdAuto(reasons)
        } else if autoHolds, autoRelease == nil {
            autoRelease = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
                self?.releaseAuto()
            }
        }
    }

    private func holdAuto(_ reasons: [AwakeSource]) {
        // Renamed with each change, so `pmset -g assertions` says what's at work.
        if autoAssertion != 0 { IOPMAssertionRelease(autoAssertion) }
        autoAssertion = 0
        let name = "Gravisterie Island: awake while \(reasons.map(\.rawValue).joined(separator: ", ")) works"
        // The system only: the screen still goes dark when it's left alone.
        let status = IOPMAssertionCreateWithName(
            kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
            name as CFString, &autoAssertion)
        guard status == kIOReturnSuccess else {
            Log.features.error("Couldn't keep the Mac awake while busy: \(status, privacy: .public)")
            autoAssertion = 0
            autoHolds = false
            return
        }
        autoHolds = true
    }

    func releaseAuto() {
        autoRelease = nil
        if autoAssertion != 0 { IOPMAssertionRelease(autoAssertion) }
        autoAssertion = 0
        autoHolds = false
    }

    /// The watched apps, measured every ten seconds while the automatic mode is on.
    private func watchApps() {
        let apps = autoAwake ? AwakeSource.allCases.filter { $0.bundleID != nil && autoSources.contains($0) } : []
        if apps.isEmpty {
            appWatch?.cancel()
            appWatch = nil
            for source in AwakeSource.allCases where source.bundleID != nil { report(source, busy: false) }
            return
        }
        guard appWatch == nil else { return }
        appWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                for source in AwakeSource.allCases {
                    guard let id = source.bundleID else { continue }
                    let watched = autoAwake && autoSources.contains(source)
                    report(source, busy: watched && appProbe.isWorking(id))
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
}

/// Whether an app is at work: it holds a power assertion of its own (qBittorrent does while it
/// downloads, if asked to), or it has used more than 3 % of a core over the last half minute.
@MainActor
struct AppWorkProbe {
    private var samples: [pid_t: [(Date, UInt64)]] = [:]

    mutating func isWorking(_ bundleID: String, now: Date = .now) -> Bool {
        let pids = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier)
        guard !pids.isEmpty else { return false }
        if Self.assertingPIDs().intersection(pids).isEmpty == false { return true }
        var busy = false
        for pid in pids {
            guard let time = Self.cpuTime(pid) else { continue }
            var history = (samples[pid] ?? []).filter { now.timeIntervalSince($0.0) <= 35 }
            history.append((now, time))
            samples[pid] = history
            if let first = history.first, now.timeIntervalSince(first.0) >= 9 {
                let share = Double(time &- first.1) / 1e9 / now.timeIntervalSince(first.0)
                if share > 0.03 { busy = true }
            }
        }
        samples = samples.filter { pids.contains($0.key) }
        return busy
    }

    /// The processes holding an assertion that keeps the Mac or its screen up.
    static func assertingPIDs() -> Set<pid_t> {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
            let byProcess = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return [] }
        let kinds: Set<String> = [
            kIOPMAssertPreventUserIdleSystemSleep, kIOPMAssertPreventUserIdleDisplaySleep,
            kIOPMAssertionTypePreventSystemSleep, "NoIdleSleepAssertion",
        ]
        return Set(
            byProcess.compactMap { pid, assertions in
                assertions.contains { kinds.contains($0[kIOPMAssertionTypeKey] as? String ?? "") }
                    ? pid.int32Value : nil
            })
    }

    /// The CPU time `pid` has used, in nanoseconds.
    static func cpuTime(_ pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else { return nil }
        // Mach time units: nanoseconds on Apple silicon once scaled.
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return (info.ri_user_time + info.ri_system_time) * UInt64(base.numer) / UInt64(max(base.denom, 1))
    }
}
