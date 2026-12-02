// SPDX-License-Identifier: MIT
// CGSize through Foundation alone makes Swift 6.3 serialize the size constants below with Double
// fields, and Release builds of NotchSurface then crash the optimizer.
import CoreGraphics
import Foundation
import Observation

/// How the notch opens and closes. Hover feedback and live activities keep their own subtle
/// motion, and Reduce Motion overrides every style.
public enum NotchAnimationStyle: String, CaseIterable, Identifiable, Sendable {
    case spring, jelly, pop, smooth, snappy, instant

    public var id: Self { self }

    public var title: String {
        switch self {
        case .spring: "Ressort"
        case .jelly: "Gelée"
        case .pop: "Pop"
        case .smooth: "Fluide"
        case .snappy: "Vif"
        case .instant: "Instantané"
        }
    }

    public var summary: String {
        switch self {
        case .spring: "Un ressort équilibré avec un léger rebond."
        case .jelly: "S'élargit, s'étire puis se stabilise."
        case .pop: "Grandit avec un rebond rapide."
        case .smooth: "Transition douce, sans rebond."
        case .snappy: "Rapide et net."
        case .instant: "Aucune animation."
        }
    }
}

/// What a display without a notch shows: a stand-in notch as tall as its menu bar, or a floating pill.
public enum NotchlessStyle: String, CaseIterable, Identifiable, Sendable {
    case notch, pill

    public var id: Self { self }

    public var title: String {
        switch self {
        case .notch: "Encoche"
        case .pill: "Pastille"
        }
    }
}

/// A keyboard shortcut, kept the way Carbon's hot keys take it: a virtual key code, the same on
/// every keyboard layout, and Carbon modifier flags. `key` is what that key typed when recorded.
public struct KeyShortcut: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    public var key: String

    // Carbon's modifier flags (Events.h), which don't need Carbon to compare.
    public static let command: UInt32 = 0x100
    public static let shift: UInt32 = 0x200
    public static let option: UInt32 = 0x800
    public static let control: UInt32 = 0x1000

    public init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// "⌃⌥O": the modifiers in the order macOS menus show them, then the key.
    public var display: String {
        let symbols: [(UInt32, String)] = [
            (Self.control, "⌃"), (Self.option, "⌥"), (Self.shift, "⇧"), (Self.command, "⌘"),
        ]
        return symbols.filter { modifiers & $0.0 != 0 }.map(\.1).joined() + key
    }
}

/// User preferences, persisted in UserDefaults. The settings UI binds to these directly.
@MainActor
@Observable
public final class NotchPreferences {
    /// Features the user turned off. Stored this way round so features added in later versions
    /// start out enabled.
    public private(set) var disabledFeatures: Set<FeatureID> {
        didSet { defaults.set(disabledFeatures.map(\.rawValue).sorted(), forKey: Key.disabledFeatures) }
    }

    /// Every feature this build offers, in the order the user arranged the tabs, hidden ones too.
    public private(set) var tabOrder: [FeatureID] {
        didSet { defaults.set(tabOrder.map(\.rawValue), forKey: Key.tabOrder) }
    }

    /// Features kept in the app drawer only: on, a click away in its grid, but out of the tab row.
    public private(set) var drawerOnly: Set<FeatureID> {
        didSet { defaults.set(drawerOnly.map(\.rawValue).sorted(), forKey: Key.drawerOnly) }
    }

    /// Show a notch on every display, not just the built-in (or main) one.
    public var showOnAllDisplays: Bool {
        didSet { defaults.set(showOnAllDisplays, forKey: Key.showOnAllDisplays) }
    }

    /// Displays without a notch that show the floating pill, by display UUID; the rest get a notch.
    public private(set) var pillDisplays: Set<String> {
        didSet { defaults.set(pillDisplays.sorted(), forKey: Key.pillDisplays) }
    }

    public func notchlessStyle(for display: String) -> NotchlessStyle {
        pillDisplays.contains(display) ? .pill : .notch
    }

    public func setNotchlessStyle(_ style: NotchlessStyle, for display: String) {
        if style == .pill { pillDisplays.insert(display) } else { pillDisplays.remove(display) }
    }

    /// How the notch opens and closes.
    public var animationStyle: NotchAnimationStyle {
        didSet { defaults.set(animationStyle.rawValue, forKey: Key.animationStyle) }
    }

    /// How the notch is drawn: the id of a theme in NotchTheme's Themes/ ("black", "glass", …).
    /// One that's gone, or from a later version, stays stored and draws as Black.
    public var themeID: String {
        didSet { defaults.set(themeID, forKey: Key.theme) }
    }

    public nonisolated static let defaultThemeID = "gravisterie"

    /// The accent picked for each theme that offers a choice, by theme id, as the theme writes it.
    public private(set) var themeAccents: [String: String] {
        didSet { defaults.set(themeAccents, forKey: Key.themeAccents) }
    }

    /// Picks `accent` for the theme `themeID`; nil goes back to the theme's own.
    public func setAccent(_ accent: String?, for themeID: String) {
        themeAccents[themeID] = accent
    }

    /// How strong each glowing theme's glow is, 0...1, by theme id.
    public private(set) var themeGlows: [String: Double] {
        didSet { defaults.set(themeGlows, forKey: Key.themeGlows) }
    }

    /// Sets the theme `themeID`'s glow, held between 0 and 1.
    public func setGlow(_ strength: Double, for themeID: String) {
        themeGlows[themeID] = min(max(strength, 0), 1)
    }

    /// How much of its own color La Gravisterie's veil lays over its glass, 0...1: the less, the more
    /// of the window behind shows through.
    public var glassVeil: Double {
        didSet {
            if glassVeil < 0 || glassVeil > 1 { glassVeil = min(max(glassVeil, 0), 1) }
            defaults.set(glassVeil, forKey: Key.glassVeil)
        }
    }

    public nonisolated static let defaultGlassVeil = 0.3

    /// The app's icon in the menu bar, a way in to the settings and to quit. The notch reaches the
    /// settings too, so it can go.
    public var showsMenuBarIcon: Bool {
        didSet { defaults.set(showsMenuBarIcon, forKey: Key.showsMenuBarIcon) }
    }

    /// A live activity when the volume changes or mutes.
    public var showsVolume: Bool {
        didSet { defaults.set(showsVolume, forKey: Key.showsVolume) }
    }

    /// A live activity when the charger connects or disconnects, the battery runs low, or it's full.
    public var showsBattery: Bool {
        didSet { defaults.set(showsBattery, forKey: Key.showsBattery) }
    }

    /// The notch shows volume changes instead of macOS's own display. Needs Accessibility access to
    /// catch the volume keys; off until the user turns it on.
    public var replacesVolumeDisplay: Bool {
        didSet { defaults.set(replacesVolumeDisplay, forKey: Key.replacesVolumeDisplay) }
    }

    /// Experimental: a Bluetooth keyboard, mouse, or trackpad's battery when it connects.
    public var showsAccessoryBattery: Bool {
        didSet { defaults.set(showsAccessoryBattery, forKey: Key.showsAccessoryBattery) }
    }

    /// Opens and closes the notch from any app. Nil once the user clears it.
    public var notchShortcut: KeyShortcut? {
        didSet {
            // Empty data means cleared; no value at all means the default.
            let data = notchShortcut.flatMap { try? JSONEncoder().encode($0) } ?? Data()
            defaults.set(data, forKey: Key.notchShortcut)
        }
    }

    // ponytail: ⌃⌥O for "open", as Notes has ⌃⌥N for a new note; Settings changes it.
    public nonisolated static let defaultNotchShortcut = KeyShortcut(
        keyCode: 31, modifiers: KeyShortcut.control | KeyShortcut.option, key: "O")

    /// Opens the Clipboard tab from any app, ready to search. Nil once the user clears it.
    public var clipboardShortcut: KeyShortcut? {
        didSet {
            let data = clipboardShortcut.flatMap { try? JSONEncoder().encode($0) } ?? Data()
            defaults.set(data, forKey: Key.clipboardShortcut)
        }
    }

    /// ⌃⌥V: V for paste, beside the notch's ⌃⌥O.
    public nonisolated static let defaultClipboardShortcut = KeyShortcut(
        keyCode: 9, modifiers: KeyShortcut.control | KeyShortcut.option, key: "V")

    /// The open notch's size, set by dragging its bottom-right corner. Always within the minimum and
    /// maximum.
    public private(set) var expandedSize: CGSize {
        didSet { defaults.set([expandedSize.width, expandedSize.height], forKey: Key.expandedSize) }
    }

    public nonisolated static let defaultExpandedSize = CGSize(width: 460, height: 290)
    /// Narrowest that still fits every tab and the controls beside them, and the shortest that still
    /// fits each tab's content.
    public nonisolated static let minimumExpandedSize = CGSize(width: 414, height: 200)
    public nonisolated static let maximumExpandedSize = CGSize(width: 720, height: 480)
    /// What VoiceOver's adjust steps through on the resize corner, smallest first: two sizes as
    /// narrow as the next step but shorter, then the default size scaled down and up, so the height
    /// follows the width.
    public nonisolated static let expandedSizeSteps =
        [minimumExpandedSize, CGSize(width: 414, height: 230)]
        + ([0.9, 1, 1.12, 1.25, 1.4, 1.56] as [CGFloat]).map { scale in
            let size = defaultExpandedSize
            return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        }

    /// Features that start off, like the camera mirror and the prompter's microphone: turning those
    /// on is the user's call. Home, a glance at other tabs, joins a row people already arranged only
    /// when they ask.
    public nonisolated static let offByDefault: Set<FeatureID> = [.home, .mirror, .prompter]

    @ObservationIgnored private let defaults: UserDefaults
    /// Features this build can offer, in tab order. The App Store edition leaves out the ones the
    /// App Sandbox can't run.
    public let available: [FeatureID]

    public init(defaults: UserDefaults = .standard, unavailable: Set<FeatureID> = []) {
        self.defaults = defaults
        let available = FeatureID.allCases.filter { !unavailable.contains($0) }
        self.available = available
        func features(_ key: String) -> Set<FeatureID> {
            Set((defaults.stringArray(forKey: key) ?? []).compactMap(FeatureID.init(rawValue:)))
        }
        // A feature that's off by default starts off the first time this Mac sees it, including on
        // an update that adds it; after that the stored choice wins.
        let disabled = features(Key.disabledFeatures).union(Self.offByDefault.subtracting(features(Key.seenFeatures)))
        disabledFeatures = disabled
        defaults.set(disabled.map(\.rawValue).sorted(), forKey: Key.disabledFeatures)
        defaults.set(FeatureID.allCases.map(\.rawValue), forKey: Key.seenFeatures)
        // The stored order, then whatever it doesn't know yet (a feature added by an update) at the end.
        var placed: Set<FeatureID> = []
        let stored = (defaults.stringArray(forKey: Key.tabOrder) ?? []).compactMap(FeatureID.init(rawValue:))
            .filter { available.contains($0) && placed.insert($0).inserted }
        tabOrder = stored + available.filter { !placed.contains($0) }
        drawerOnly = features(Key.drawerOnly)
        showOnAllDisplays = defaults.bool(forKey: Key.showOnAllDisplays)
        pillDisplays = Set(defaults.stringArray(forKey: Key.pillDisplays) ?? [])
        animationStyle = defaults.string(forKey: Key.animationStyle).flatMap(NotchAnimationStyle.init) ?? .spring
        themeID = defaults.string(forKey: Key.theme) ?? Self.defaultThemeID
        themeAccents = defaults.dictionary(forKey: Key.themeAccents) as? [String: String] ?? [:]
        themeGlows = defaults.dictionary(forKey: Key.themeGlows) as? [String: Double] ?? [:]
        // The veil set by hand with `defaults write … gravisterie.veil` before it had a slider still counts.
        glassVeil = min(
            max(
                defaults.object(forKey: Key.glassVeil) as? Double ?? defaults.object(forKey: "gravisterie.veil") as? Double
                    ?? Self.defaultGlassVeil, 0), 1)
        showsVolume = defaults.object(forKey: Key.showsVolume) as? Bool ?? true
        showsBattery = defaults.object(forKey: Key.showsBattery) as? Bool ?? true
        showsMenuBarIcon = defaults.object(forKey: Key.showsMenuBarIcon) as? Bool ?? true
        replacesVolumeDisplay = defaults.bool(forKey: Key.replacesVolumeDisplay)
        showsAccessoryBattery = defaults.bool(forKey: Key.showsAccessoryBattery)
        // Stored empty means cleared; nothing stored means the default.
        func shortcut(_ key: String, default value: KeyShortcut) -> KeyShortcut? {
            guard let data = defaults.data(forKey: key) else { return value }
            return try? JSONDecoder().decode(KeyShortcut.self, from: data)
        }
        notchShortcut = shortcut(Key.notchShortcut, default: Self.defaultNotchShortcut)
        clipboardShortcut = shortcut(Key.clipboardShortcut, default: Self.defaultClipboardShortcut)
        if let size = defaults.array(forKey: Key.expandedSize) as? [Double], size.count == 2 {
            expandedSize = Self.clamped(CGSize(width: size[0], height: size[1]))
        } else {
            expandedSize = Self.defaultExpandedSize
        }
    }

    /// Resizes the open notch, keeping it within the minimum and maximum.
    public func resizeExpanded(to size: CGSize) {
        expandedSize = Self.clamped(size)
    }

    /// The next size up or down from the current one, or nil at the largest or smallest. Steps are
    /// ordered by area, since the two smallest share a width.
    public func expandedSizeStep(larger: Bool) -> CGSize? {
        let area = expandedSize.width * expandedSize.height
        let steps = Self.expandedSizeSteps
        return larger
            ? steps.first { $0.width * $0.height > area + 1 } : steps.last { $0.width * $0.height < area - 1 }
    }

    nonisolated static func clamped(_ size: CGSize) -> CGSize {
        CGSize(
            width: min(max(size.width, minimumExpandedSize.width), maximumExpandedSize.width),
            height: min(max(size.height, minimumExpandedSize.height), maximumExpandedSize.height))
    }

    /// Enabled features in tab order: everything the notch can open, from the row or the drawer.
    public var tabs: [FeatureID] { tabOrder.filter { !disabledFeatures.contains($0) } }

    /// The tab row: enabled features not kept in the drawer only.
    public var rowTabs: [FeatureID] { tabs.filter { !drawerOnly.contains($0) } }

    /// Takes a feature off the tab row and keeps it, still on, in the drawer.
    public func moveToDrawer(_ feature: FeatureID) {
        drawerOnly.insert(feature)
    }

    public func isEnabled(_ feature: FeatureID) -> Bool { !disabledFeatures.contains(feature) }

    public func setEnabled(_ feature: FeatureID, _ enabled: Bool) {
        if enabled { disabledFeatures.remove(feature) } else { disabledFeatures.insert(feature) }
    }

    /// Puts `feature` at `index` in the tab row, turning it on and out of the drawer if need be.
    /// Features off the row keep their places around it, so one brought back returns where it was.
    public func place(_ feature: FeatureID, at index: Int) {
        guard tabOrder.contains(feature) else { return }
        let others = rowTabs.filter { $0 != feature }
        var order = tabOrder.filter { $0 != feature }
        let index = min(max(index, 0), others.count)
        if index < others.count, let next = order.firstIndex(of: others[index]) {
            order.insert(feature, at: next)
        } else if let last = others.last, let previous = order.firstIndex(of: last) {
            order.insert(feature, at: previous + 1)
        } else {
            order.insert(feature, at: 0)
        }
        tabOrder = order
        disabledFeatures.remove(feature)
        drawerOnly.remove(feature)
    }

    /// Restores every preference to its default.
    public func reset() {
        disabledFeatures = Self.offByDefault
        tabOrder = available
        drawerOnly = []
        showOnAllDisplays = false
        pillDisplays = []
        animationStyle = .spring
        themeID = Self.defaultThemeID
        themeAccents = [:]
        themeGlows = [:]
        glassVeil = Self.defaultGlassVeil
        expandedSize = Self.defaultExpandedSize
        showsVolume = true
        showsBattery = true
        showsMenuBarIcon = true
        replacesVolumeDisplay = false
        showsAccessoryBattery = false
        notchShortcut = Self.defaultNotchShortcut
        clipboardShortcut = Self.defaultClipboardShortcut
    }

    private enum Key {
        static let disabledFeatures = "disabledFeatures"
        static let tabOrder = "tabOrder"
        static let drawerOnly = "drawerOnly"
        static let seenFeatures = "seenFeatures"
        static let showOnAllDisplays = "showOnAllDisplays"
        static let pillDisplays = "pillDisplays"
        static let animationStyle = "animationStyle"
        static let theme = "theme"
        static let themeAccents = "themeAccents"
        static let themeGlows = "themeGlows"
        static let glassVeil = "glassVeil"
        static let expandedSize = "expandedSize"
        static let showsVolume = "showsVolume"
        static let showsBattery = "showsBattery"
        static let showsMenuBarIcon = "showsMenuBarIcon"
        static let replacesVolumeDisplay = "replacesVolumeDisplay"
        static let showsAccessoryBattery = "showsAccessoryBattery"
        static let notchShortcut = "notchShortcut"
        static let clipboardShortcut = "clipboardShortcut"
    }
}

/// Calls `apply` now, then again after every change to an observable property it read.
@MainActor
public func observeContinuously(_ apply: @escaping @MainActor () -> Void) {
    withObservationTracking(apply) {
        Task { @MainActor in observeContinuously(apply) }
    }
}
