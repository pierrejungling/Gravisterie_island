// SPDX-License-Identifier: MIT
import AVFoundation
import NotchCore
import Observation
import SwiftUI

/// Camera permission, as the mirror needs it.
public enum CameraAccess: Equatable, Sendable {
    case notDetermined
    case denied
    case granted

    init() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: self = .granted
        case .notDetermined: self = .notDetermined
        default: self = .denied  // denied or restricted
        }
    }
}

/// A mirror from the camera, across the tab, with guides to frame your face and a light on the
/// screen's edge. The camera runs only while this tab is on screen and
/// access is granted, and stops the moment the notch closes or switches tabs; nothing is recorded.
/// The camera is asked for only when the user taps Continue. Every setting is remembered.
@MainActor
@Observable
public final class MirrorFeature: NotchFeature {
    public let id = FeatureID.mirror
    public var phase: FeaturePhase = .stopped {
        didSet { update() }
    }
    public private(set) var access = CameraAccess()
    /// Whether frames are flowing; false before the camera starts and after it stops.
    public private(set) var isRunning = false
    /// No camera could be opened, for example on a Mac mini with none attached.
    public private(set) var cameraMissing = false

    public var warmth: Warmth {
        didSet { defaults.set(warmth.rawValue, forKey: Key.warmth) }
    }
    /// The lines drawn over the round mirror.
    public var guides: Set<Guide> {
        didSet { defaults.set(guides.map(\.rawValue).sorted(), forKey: Key.guides) }
    }
    /// Flipped left to right, as a mirror shows you; off, as others see you.
    public var mirrored: Bool {
        didSet { defaults.set(mirrored, forKey: Key.mirrored) }
    }
    /// The frame's edge glows, to light a face in a dark room.
    public var fillLight: Bool {
        didSet { defaults.set(fillLight, forKey: Key.fillLight) }
    }
    /// The full view's zoom from the center, one of `zooms`.
    public var zoom: Double {
        didSet { defaults.set(zoom, forKey: Key.zoom) }
    }

    public static let zooms: [Double] = [1, 1.5, 2]

    /// A camera the mirror can show.
    public struct Camera: Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
    }

    /// The cameras there are now, refreshed whenever the tab opens or one comes or goes.
    public private(set) var cameras: [Camera] = []
    /// The camera chosen; nil for the system's default.
    public var cameraID: String? {
        didSet {
            defaults.set(cameraID, forKey: Key.camera)
            if cameraID != oldValue { restart() }
        }
    }
    /// The name of the camera showing now.
    public private(set) var cameraName: String?

    /// The edge light's color: the screen's white, cooled or warmed.
    public enum Warmth: String, CaseIterable, Sendable {
        case cool, neutral, warm

        public var title: String { rawValue.capitalized }

        /// The one after it, round again after Warm.
        public var next: Warmth {
            switch self {
            case .cool: .neutral
            case .neutral: .warm
            case .warm: .cool
            }
        }
    }

    /// A line over the mirror, to center your face and level your eyes.
    public enum Guide: String, CaseIterable, Sendable {
        case center, eyes, thirds

        public var title: String {
            switch self {
            case .center: "Ligne du centre"
            case .eyes: "Ligne des yeux"
            case .thirds: "Tiers"
            }
        }

        /// The key that toggles it while the notch has the keyboard.
        public var key: Character {
            switch self {
            case .center: "c"
            case .eyes: "e"
            case .thirds: "t"
            }
        }
    }

    @ObservationIgnored let camera = CameraSession()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private enum Key {
        static let warmth = "mirror.warmth"
        static let guides = "mirror.guides"
        static let mirrored = "mirror.mirrored"
        static let fillLight = "mirror.fillLight"
        static let zoom = "mirror.zoom"
        static let camera = "mirror.camera"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        warmth = defaults.string(forKey: Key.warmth).flatMap(Warmth.init(rawValue:)) ?? .warm
        let guides = defaults.stringArray(forKey: Key.guides)?.compactMap(Guide.init(rawValue:))
        self.guides = guides.map(Set.init) ?? [.center, .eyes]
        mirrored = defaults.object(forKey: Key.mirrored) as? Bool ?? true
        fillLight = defaults.bool(forKey: Key.fillLight)
        let zoom = defaults.double(forKey: Key.zoom)
        self.zoom = Self.zooms.contains(zoom) ? zoom : 1
        cameraID = defaults.string(forKey: Key.camera)
        // A camera interrupted (another app took it), lost on an error, plugged in or out: the mirror
        // starts again if it should be showing.
        let names: [Notification.Name] = [
            AVCaptureSession.interruptionEndedNotification, AVCaptureSession.runtimeErrorNotification,
            AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification,
        ]
        for name in names {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.restart() }
                })
        }
    }

    public var view: some View { MirrorView(mirror: self) }

    public func toggle(_ guide: Guide) {
        guides.formSymmetricDifference([guide])
    }

    /// The camera runs only while its picture can be seen.
    nonisolated static func runsCamera(phase: FeaturePhase, access: CameraAccess) -> Bool {
        phase == .foreground && access == .granted
    }

    public func requestAccess() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
    }

    private func update() {
        access = CameraAccess()
        cameras = CameraSession.available().map { Camera(id: $0.uniqueID, name: $0.localizedName) }
        let run = Self.runsCamera(phase: phase, access: access)
        camera.run(run, preferred: cameraID) { [weak self] running, missing, name in
            Task { @MainActor in
                guard let self else { return }
                self.isRunning = running
                self.cameraMissing = missing
                self.cameraName = name
                Log.features.info("Mirror camera \(running ? "running" : "stopped", privacy: .public)")
            }
        }
    }

    /// Stops the camera and starts it afresh, if the mirror is showing: for a camera that froze, came
    /// back, or was changed.
    public func restart() {
        guard Self.runsCamera(phase: phase, access: CameraAccess()) else { return update() }
        camera.stop { [weak self] in Task { @MainActor in self?.update() } }
    }
}

/// The capture session, confined to its own queue because starting and stopping it blocks for a
/// moment. The camera is chosen again at each start, since a lid closes and webcams come and go, and a
/// start that doesn't take is tried again, since a camera another app just let go can be slow to free.
final class CameraSession: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "cafe.opennotch.mirror", qos: .userInitiated)

    /// The cameras that can film now. A closed MacBook's camera is still listed, but suspended.
    static func available() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video,
            position: .unspecified
        ).devices.filter { !$0.isSuspended && $0.isConnected }
    }

    /// Starts or stops the camera, then reports whether it runs, whether no camera was found, and the
    /// name of the one showing.
    func run(
        _ running: Bool, preferred: String?,
        completion: @escaping @Sendable (_ running: Bool, _ missing: Bool, _ name: String?) -> Void
    ) {
        queue.async { [self] in
            var missing = false
            if running {
                missing = !configure(preferred: preferred)
                if !missing {
                    for attempt in 0..<4 where !session.isRunning {
                        if attempt > 0 { Thread.sleep(forTimeInterval: 0.4) }
                        session.startRunning()
                    }
                }
            } else if session.isRunning {
                session.stopRunning()
            }
            let name = (session.inputs.first as? AVCaptureDeviceInput)?.device.localizedName
            completion(session.isRunning, missing, name)
        }
    }

    /// Stops the camera and lets its input go, so the next start opens it afresh.
    func stop(then done: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            session.commitConfiguration()
            done()
        }
    }

    /// The chosen camera when it can film, else the system's default, else the built-in one, else any.
    /// An input whose camera went away is replaced.
    private func configure(preferred: String?) -> Bool {
        let usable = Self.available()
        let systemDefault = AVCaptureDevice.default(for: .video)
        guard
            let device = usable.first(where: { $0.uniqueID == preferred })
                ?? usable.first(where: { $0.uniqueID == systemDefault?.uniqueID })
                ?? usable.first(where: { $0.deviceType == .builtInWideAngleCamera })
                ?? usable.first
        else { return false }
        if let current = (session.inputs.first as? AVCaptureDeviceInput)?.device,
            current.uniqueID == device.uniqueID, current.isConnected, !current.isSuspended
        {
            return true
        }
        guard let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        // The mirror is a few hundred points wide: 720p is plenty and keeps the camera cheap.
        session.sessionPreset = .medium
        if session.canAddInput(input) { session.addInput(input) }
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        session.commitConfiguration()
        Log.features.info("Mirror camera: \(device.localizedName, privacy: .public)")
        return !session.inputs.isEmpty
    }
}
