// SPDX-License-Identifier: MIT
import AppKit
import CoreAudio
import NotchCore
import Observation

/// Keeps one microphone as the Mac's input whenever it's plugged in. macOS often hands the input back
/// to the built-in microphone after a restart, a sleep, or a dock reconnect; this puts the preferred
/// one back. It only listens to Core Audio's notifications (and to waking up), never a timer, and
/// works whether or not the Sound tab is on.
///
/// Picking another input in the Sound tab is respected until the preferred one is plugged in again,
/// the Mac wakes, or the app restarts.
@MainActor
@Observable
public final class PreferredMicrophone {
    public struct Microphone: Hashable, Sendable {
        var id: AudioObjectID = 0
        public var uid: String
        public var name: String
    }

    public static let shared = PreferredMicrophone()

    /// The one to keep, nil to leave the input to macOS.
    public private(set) var preferred: Microphone? {
        didSet {
            defaults.set(preferred?.uid, forKey: Key.uid)
            defaults.set(preferred?.name, forKey: Key.name)
        }
    }
    /// The inputs connected now.
    public private(set) var inputs: [Microphone] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var listeners: [PropertyListener] = []
    @ObservationIgnored private var wake: NSObjectProtocol?
    /// The user picked another input here: leave it until the preferred one comes back.
    @ObservationIgnored private var overridden = false
    @ObservationIgnored private var wasConnected = false
    /// When the input was last put back, to stop a tug of war with another app doing the same.
    @ObservationIgnored private var corrections: [Date] = []

    private enum Key {
        static let uid = "microphone.preferred.uid"
        static let name = "microphone.preferred.name"
        /// "Leave it to macOS" was chosen, so no microphone is picked on its own again.
        static let off = "microphone.preferred.off"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let uid = defaults.string(forKey: Key.uid), let name = defaults.string(forKey: Key.name) {
            preferred = Microphone(uid: uid, name: name)
        }
    }

    public func start() {
        guard listeners.isEmpty else { return }
        listeners = [
            PropertyListener(.system, kAudioHardwarePropertyDevices) { [weak self] in self?.changed() },
            PropertyListener(.system, kAudioHardwarePropertyDefaultInputDevice) { [weak self] in self?.changed() },
        ].compactMap { $0 }
        wake = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.overridden = false
                self?.changed()
            }
        }
        changed()
    }

    /// Keeps `microphone` from now on, or nothing.
    public func choose(_ microphone: Microphone?) {
        preferred = microphone
        defaults.set(microphone == nil, forKey: Key.off)
        overridden = false
        corrections = []
        changed()
    }

    /// The user picked an input by hand in the Sound tab.
    func userPicked(uid: String) {
        overridden = preferred != nil && uid != preferred?.uid
    }

    /// Looks now, and again a few seconds on: devices arrive one by one, and macOS may switch the
    /// input just after one does.
    private func changed() {
        apply()
        Task { [weak self] in
            for delay in [1.5, 5.0] {
                try? await Task.sleep(for: .seconds(delay))
                self?.apply()
            }
        }
    }

    private func apply() {
        let found = Self.connected()
        if found != inputs { inputs = found }
        // The first time, a Razer microphone is taken as the one to keep.
        if preferred == nil, !defaults.bool(forKey: Key.off),
            let razer = found.first(where: { $0.name.localizedCaseInsensitiveContains("razer") })
        {
            preferred = razer
        }
        let match = Self.match(preferred, in: found)
        if match != nil, !wasConnected { overridden = false }  // plugged in again
        wasConnected = match != nil
        guard let match else { return }
        let current = AudioObjectID.system.read(
            kAudioHardwarePropertyDefaultInputDevice, default: AudioObjectID(kAudioObjectUnknown))
        guard !overridden, current != match.id else { return }
        corrections.removeAll { Date().timeIntervalSince($0) > 20 }
        guard corrections.count < 6 else {
            Log.mixer.error("Something else keeps changing the input; leaving it for a moment")
            return
        }
        corrections.append(.now)
        Log.mixer.info("Input back to \(match.name, privacy: .public)")
        AudioObjectID.system.write(kAudioHardwarePropertyDefaultInputDevice, match.id)
    }

    /// The preferred microphone among those connected: the same one, else one with its name, since a
    /// USB microphone's identifier changes with the port or the dock it's plugged into.
    nonisolated static func match(_ preferred: Microphone?, in inputs: [Microphone]) -> Microphone? {
        guard let preferred else { return nil }
        return inputs.first { $0.uid == preferred.uid } ?? inputs.first { $0.name == preferred.name }
    }

    private static func connected() -> [Microphone] {
        AudioObjectID.system.readList(kAudioHardwarePropertyDevices).compactMap { device in
            guard
                device.read(
                    kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: kAudioObjectPropertyScopeInput,
                    default: UInt32(0)) != 0,
                device.read(kAudioDevicePropertyIsHidden, default: UInt32(0)) == 0,
                let uid = device.readString(kAudioDevicePropertyDeviceUID), !uid.hasPrefix("cafe.opennotch.")
            else { return nil }
            return Microphone(id: device, uid: uid, name: device.readString(kAudioObjectPropertyName) ?? uid)
        }
    }
}
