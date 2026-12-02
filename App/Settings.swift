// SPDX-License-Identifier: MIT
import AppKit
import Carbon.HIToolbox
import NotchCore
import NotchFeatures
import NotchTheme
import ServiceManagement
import SwiftUI

/// Accessory apps have no app menu, so Settings opens from the menu bar item or the notch's gear
/// button, and activates the app while it's up. It's laid out like System Settings: a sidebar of
/// pages, each marked by a colored icon, and the chosen page as a grouped form.
@MainActor
final class SettingsWindowController {
    private let preferences: NotchPreferences
    private let updater: Updater
    private let notchKey: HotKey
    private let clipboardKey: HotKey
    private let previewAnimation: () -> Void
    private let featureSettings: (FeatureID) -> AnyView?
    private let selection = SettingsSelection()
    private var window: NSWindow?

    /// `featureSettings` supplies each tab's own settings, as the sections of its page.
    init(
        preferences: NotchPreferences, updater: Updater, notchKey: HotKey, clipboardKey: HotKey,
        previewAnimation: @escaping () -> Void, featureSettings: @escaping (FeatureID) -> AnyView?
    ) {
        self.preferences = preferences
        self.updater = updater
        self.notchKey = notchKey
        self.clipboardKey = clipboardKey
        self.previewAnimation = previewAnimation
        self.featureSettings = featureSettings
    }

    /// Shows Settings, on `page` when one is given.
    func show(_ page: SettingsSelection.Page? = nil) {
        if let page { selection.page = page }
        if window == nil {
            let root = SettingsView(
                preferences: preferences, updater: updater, notchKey: notchKey, clipboardKey: clipboardKey,
                previewAnimation: previewAnimation, featureSettings: featureSettings, selection: selection)
            let host = NSHostingController(rootView: root)
            // The page's name goes in the toolbar, over a sidebar that runs to the top of the window.
            host.sceneBridgingOptions = [.title, .toolbars]
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.title = selection.page.title  // SwiftUI brings the title over when the page changes
            window.isReleasedWhenClosed = false
            window.setContentSize(SettingsView.size)
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Which Settings page is showing, so the notch and the menu bar item can open a given one.
@MainActor
@Observable
final class SettingsSelection {
    enum Page: Hashable {
        case about, general, appearance, displays, activities
        case feature(FeatureID)
    }
    var page = Page.general
}

struct SettingsView: View {
    /// System Settings' proportions: a fixed width, and taller if you like.
    static let size = CGSize(width: 715, height: 720)

    let preferences: NotchPreferences
    let updater: Updater
    let notchKey: HotKey
    let clipboardKey: HotKey
    let previewAnimation: () -> Void
    let featureSettings: (FeatureID) -> AnyView?
    @Bindable var selection: SettingsSelection

    var body: some View {
        NavigationSplitView {
            List(selection: $selection.page) {
                AppRow().tag(SettingsSelection.Page.about)
                Section {
                    ForEach([SettingsSelection.Page.general, .appearance, .displays, .activities], id: \.self) {
                        SidebarRow(page: $0).tag($0)
                    }
                }
                Section("Onglets") {
                    ForEach(preferences.tabOrder, id: \.self) { feature in
                        SidebarRow(page: .feature(feature), off: !preferences.isEnabled(feature))
                            .tag(SettingsSelection.Page.feature(feature))
                    }
                }
            }
            .frame(minWidth: 215)  // the column width modifier is ignored in a hosted split view
            .toolbar(removing: .sidebarToggle)
        } detail: {
            page
                .id(selection.page)  // each page opens scrolled to its top
                .navigationTitle(selection.page.title)
        }
        .frame(width: Self.size.width)
        .frame(minHeight: 460, idealHeight: Self.size.height)
    }

    @ViewBuilder private var page: some View {
        switch selection.page {
        case .about: AboutSettings(updater: updater)
        case .general: GeneralPage(preferences: preferences, notchKey: notchKey, clipboardKey: clipboardKey)
        case .appearance: AppearancePage(preferences: preferences, previewAnimation: previewAnimation)
        case .displays: DisplaysPage(preferences: preferences)
        case .activities: ActivitiesPage(preferences: preferences)
        case .feature(let feature):
            FeaturePage(feature: feature, preferences: preferences, settings: featureSettings(feature))
        }
    }
}

extension SettingsSelection.Page {
    var title: String {
        switch self {
        case .about: "À propos"
        case .general: "Général"
        case .appearance: "Apparence"
        case .displays: "Écrans"
        case .activities: "Activités en direct"
        case .feature(let feature): feature.title
        }
    }

    /// Its icon: a white symbol on a color, after the Apple app or System Settings pane it's closest to.
    fileprivate var icon: (symbol: String, color: Color) {
        switch self {
        case .about: ("info.circle", .gray)
        case .general: ("gearshape", .gray)
        case .appearance: ("paintbrush", .indigo)
        case .displays: ("display", .blue)
        case .activities: ("bell.badge", .red)
        case .feature(let feature):
            switch feature {
            case .media: ("play", .pink)
            case .sound: (feature.symbol, .red)
            case .shelf: (feature.symbol, .blue)
            case .clipboard: (feature.symbol, .teal)
            case .calendar: (feature.symbol, .red)
            case .tasks: (feature.symbol, .orange)
            case .notes: (feature.symbol, .yellow)
            case .shortcuts: (feature.symbol, .indigo)
            case .timer: (feature.symbol, .orange)
            case .network: ("arrow.up.arrow.down", .blue)
            case .mirror: (feature.symbol, .green)
            case .prompter: (feature.symbol, .cyan)
            case .home: (feature.symbol, .indigo)
            case .usage: (feature.symbol, .purple)
            case .agents: (feature.symbol, .gray)
            case .respire: (feature.symbol, .orange)
            case .printer: (feature.symbol, .green)
            case .sensors: (feature.symbol, .red)
            case .downloads: (feature.symbol, .blue)
            }
        }
    }

    /// One line under its name at the top of the page.
    fileprivate var summary: String {
        switch self {
        case .about: "L'app, sa version et où trouver de l'aide."
        case .general: "Ouverture à la connexion, raccourcis clavier et réinitialisation."
        case .appearance: "L'aspect du panneau ouvert, et sa façon de s'ouvrir et de se fermer."
        case .displays: "Les écrans qui affichent l'encoche, et ce que montrent ceux qui n'en ont pas."
        case .activities: "Ce que l'encoche fermée affiche un instant quand quelque chose change."
        case .feature(let feature):
            switch feature {
            case .media: "La lecture en cours dans toute app, avec pochette, commandes et forme d'onde."
            case .sound: "Haut-parleurs, micro et le volume de chaque app."
            case .shelf: "Les fichiers déposés sur l'encoche, à portée pour les glisser, les prévisualiser ou les partager."
            case .clipboard: "L'historique de tes copies, avec recherche et favoris."
            case .calendar: "Les événements du jour, avec bouton Rejoindre et compte à rebours des appels."
            case .tasks: "Tes rappels, synchronisés avec ton iPhone via iCloud."
            case .notes: "Des notes Markdown enregistrées pendant la frappe."
            case .shortcuts: "Tes raccourcis de l'app Raccourcis, à un clic."
            case .timer: "Minuteurs, chronomètre avec tours et anti-veille."
            case .network: "Tes débits montant et descendant, et ta consommation."
            case .mirror: "Ta caméra, active seulement quand son onglet est ouvert."
            case .prompter: "Un texte sous la caméra qui suit ta voix ou défile seul."
            case .home: "Musique, journée et script en un coup d'œil, en cartes qui ouvrent leur onglet."
            case .usage: "La consommation de chacun de tes abonnements IA."
            case .agents: "Quand Claude Code ou Codex a besoin de toi ou a terminé."
            case .respire: "Le logo Apple lumineux du MacBook : respiration, fixe, macOS ou éteint."
            case .printer: "Ton imprimante Bambu Lab : avancement, heure de fin, températures et bobines."
            case .downloads: "Ce qui arrive dans Téléchargements : avancement, vitesse et temps restant dans l'île, et les derniers fichiers."
            case .sensors: "Températures de la puce, du SSD et de la batterie, ventilateurs, consommation et charge de chaque cœur."
            }
        }
    }
}

/// A white symbol on a colored rounded square, the way System Settings marks its panes.
private struct SettingsIcon: View {
    let page: SettingsSelection.Page
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: page.icon.symbol)
            .symbolVariant(.fill)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(page.icon.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// ILoveNotch itself, at the top of the sidebar where System Settings puts your account: it opens
/// About.
private struct AppRow: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Gravisterie Island").font(.headline)
                Text("Version \(Updater.version)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// A page in the sidebar: its icon and name, and "Off" for a tab that's turned off.
private struct SidebarRow: View {
    let page: SettingsSelection.Page
    var off = false

    var body: some View {
        HStack {
            Label {
                Text(page.title)
            } icon: {
                SettingsIcon(page: page)
            }
            Spacer(minLength: 4)
            if off { Text("Désactivé").foregroundStyle(.secondary) }
        }
    }
}

/// A page as System Settings lays one out: its icon, name, and what it's for, with the tab's
/// switch when it's a tab, then its settings in groups.
private struct SettingsPage<Content: View>: View {
    let page: SettingsSelection.Page
    var isOn: Binding<Bool>?
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    SettingsIcon(page: page, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(page.title).font(.headline)
                        Text(page.summary).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if let isOn {
                        Toggle(page.title, isOn: isOn).labelsHidden().toggleStyle(.switch)
                    }
                }
                .padding(.vertical, 2)
            }
            content
        }
        .formStyle(.grouped)
    }
}

/// A tab's page: its switch, then its own settings while it's on.
private struct FeaturePage: View {
    let feature: FeatureID
    let preferences: NotchPreferences
    let settings: AnyView?

    var body: some View {
        // A closure, not a method reference: see GeneralPage.
        let isOn = Binding(get: { preferences.isEnabled(feature) }, set: { preferences.setEnabled(feature, $0) })
        SettingsPage(page: .feature(feature), isOn: isOn) {
            if preferences.isEnabled(feature), let settings { settings }
        }
    }
}

private struct GeneralPage: View {
    @Bindable var preferences: NotchPreferences
    let notchKey: HotKey
    let clipboardKey: HotKey
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var confirmsReset = false

    var body: some View {
        SettingsPage(page: .general) {
            Section {
                // A closure, not a method reference: converting the method to Binding's isolated
                // setter type crashes the Swift 6.3 compiler in IRGen.
                Toggle("Ouvrir à la connexion", isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                Toggle(isOn: $preferences.showsMenuBarIcon) {
                    Text("Afficher l'icône dans la barre des menus")
                    Text("Les réglages restent accessibles depuis la roue crantée de l'île.")
                }
            }
            Section("Raccourcis clavier") {
                LabeledContent {
                    ShortcutRecorder(shortcut: $preferences.notchShortcut, hotKey: notchKey)
                } label: {
                    Text("Ouvrir l'encoche")
                    shortcutNote(
                        notchKey, preferences.notchShortcut,
                        "Depuis n'importe quelle app, sur l'écran du pointeur. Refais le raccourci ou Échap pour fermer.")
                }
                if preferences.isEnabled(.clipboard) {
                    LabeledContent {
                        ShortcutRecorder(shortcut: $preferences.clipboardShortcut, hotKey: clipboardKey)
                    } label: {
                        Text("Chercher dans le presse-papiers")
                        shortcutNote(
                            clipboardKey, preferences.clipboardShortcut,
                            "Ouvre le presse-papiers prêt à la saisie ; Entrée copie le premier résultat.")
                    }
                }
            }
            Section {
                LabeledContent {
                    Button("Réinitialiser\u{2026}", role: .destructive) { confirmsReset = true }
                } label: {
                    Text("Réglages par défaut")
                    Text("Onglets, ordre, raccourcis, apparence et écrans. Notes, étagère et historique sont conservés.")
                }
                .confirmationDialog("Réinitialiser les réglages de Gravisterie Island ?", isPresented: $confirmsReset) {
                    Button("Réinitialiser", role: .destructive) { preferences.reset() }
                } message: {
                    Text("Les onglets reprennent leur place, avec les raccourcis et l'aspect d'origine.")
                }
            }
        }
    }

    /// What a shortcut does, or that another app already has it.
    private func shortcutNote(_ hotKey: HotKey, _ shortcut: KeyShortcut?, _ explanation: String) -> Text {
        hotKey.isAvailable
            ? Text(explanation)
            : Text("Une autre app utilise déjà \(shortcut?.display ?? "ce raccourci"). Choisis-en un autre.").foregroundStyle(.red)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct AppearancePage: View {
    @Bindable var preferences: NotchPreferences
    let previewAnimation: () -> Void
    /// The veil at the slider's opaque end; the slider's clear end is no veil at all.
    private static let opaqueVeil = 0.8

    var body: some View {
        SettingsPage(page: .appearance) {
            Section("Thème") {
                ThemePicker(themeID: $preferences.themeID, glassAvailable: Self.glassAvailable)
                    // Shows the new look right away, the way Preview shows an animation.
                    .onChange(of: preferences.themeID) { previewAnimation() }
            }
            Section {
                let theme = Themes.theme(preferences.themeID)
                LabeledContent("Thème", value: theme.name)
                if let choices = theme.accentChoices, !choices.isEmpty {
                    LabeledContent("Couleur d'accent") {
                        AccentPicker(
                            choices: choices,
                            picked: preferences.themeAccents[theme.id] ?? theme.colors.accent.text
                        ) { preferences.setAccent($0, for: theme.id) }
                    }
                }
                // La Gravisterie's glass, as clear as the slider says: the veil of its color goes the other way.
                if theme.surface.pattern?.kind == .topo {
                    LabeledContent("Transparence") {
                        HStack(spacing: 8) {
                            Slider(
                                value: Binding(
                                    get: { 1 - preferences.glassVeil / Self.opaqueVeil },
                                    set: { preferences.glassVeil = Self.opaqueVeil * (1 - $0) }),
                                in: 0...1
                            )
                            .frame(width: 160)
                            .accessibilityLabel("Transparence du panneau")
                            Text("\(Int(((1 - preferences.glassVeil / Self.opaqueVeil) * 100).rounded())) %")
                                .monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                        }
                    }
                }
                if let glow = theme.surface.glow {
                    LabeledContent("Halo") {
                        Slider(
                            value: Binding(
                                get: { preferences.themeGlows[theme.id] ?? glow.strength },
                                set: { preferences.setGlow($0, for: theme.id) }),
                            in: 0...1
                        )
                        .frame(width: 160)
                        .accessibilityLabel("Intensité du halo")
                    }
                }
            } footer: {
                if let themeNote { Text(themeNote).foregroundStyle(.secondary) }
            }
            Section {
                LabeledContent {
                    HStack {
                        Picker("Ouverture et fermeture", selection: $preferences.animationStyle) {
                            ForEach(NotchAnimationStyle.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Button("Aperçu", action: previewAnimation)
                    }
                } label: {
                    Text("Ouverture et fermeture")
                    Text(preferences.animationStyle.summary)
                }
                LabeledContent {
                    HStack {
                        Text("\(Int(preferences.expandedSize.width)) × \(Int(preferences.expandedSize.height))")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button("Réinitialiser") { preferences.resizeExpanded(to: NotchPreferences.defaultExpandedSize) }
                            .disabled(preferences.expandedSize == NotchPreferences.defaultExpandedSize)
                    }
                } label: {
                    Text("Taille du panneau ouvert")
                    Text("Tire le coin inférieur droit du panneau pour changer sa taille.")
                }
            }
        }
    }

    /// Liquid Glass came with macOS 26.
    private static var glassAvailable: Bool {
        if #available(macOS 26, *) { true } else { false }
    }

    /// About glass, while a glass theme is chosen or can't be.
    private var themeNote: String? {
        let hasGlass = Themes.all.contains { $0.surface.kind == .glass }
        guard Self.glassAvailable else { return hasGlass ? "Le verre demande macOS 26 ou plus récent." : nil }
        guard Themes.theme(preferences.themeID).surface.kind == .glass else { return nil }
        let note =
            "Le verre laisse voir le bureau à travers le panneau ouvert. Fermée, l'encoche "
            + "reste noire."
        let accessibility = NSWorkspace.shared
        let solid =
            accessibility.accessibilityDisplayShouldReduceTransparency
            || accessibility.accessibilityDisplayShouldIncreaseContrast
        return solid ? note + " Réduire la transparence et Augmenter le contraste la gardent noire." : note
    }
}

/// Every bundled theme as a small open notch in its own look over a wallpaper, across the page,
/// picked the way System Settings picks a wallpaper. A new file in NotchTheme's Themes/ shows up here.
private struct ThemePicker: View {
    @Binding var themeID: String
    let glassAvailable: Bool

    var body: some View {
        let chosen = Themes.theme(themeID).id
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 14)], spacing: 14) {
            ForEach(Themes.all) { option in
                let selected = option.id == chosen
                Button {
                    themeID = option.id
                } label: {
                    VStack(spacing: 6) {
                        ThemePreview(theme: option)
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        selected ? Color.accentColor : .primary.opacity(0.12),
                                        lineWidth: selected ? 2.5 : 1)
                            }
                        HStack(spacing: 4) {
                            if selected {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                            }
                            Text(option.name)
                        }
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(option.surface.kind == .glass && !glassAvailable)
                .accessibilityLabel(option.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }
}

/// A theme in miniature, drawn by the theme itself: its notch over a wallpaper, with four tabs in its
/// icons (the first chosen, in its selection style), a track title in its display face, a seek line
/// in its accent, and a play button on its controls.
private struct ThemePreview: View {
    let theme: Theme

    var body: some View {
        let notch = UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14, style: .continuous)
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [AboutSettings.peach, AboutSettings.coral, .indigo], startPoint: .topLeading,
                endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 3) {
                    ForEach([FeatureID.media, .shelf, .calendar, .timer], id: \.self) { tab in
                        ThemeIcon(tab, size: 11)
                            .padding(3)
                            .themeSelectionInk(tab == .media)
                            .background {
                                if tab == .media { SelectionMark() }
                            }
                    }
                }
                Text("Midnight City")
                    .themeFont(.display, size: 11, weight: .semibold)
                    .foregroundStyle(.themeInk)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    ZStack(alignment: .leading) {
                        Capsule().fill(.themeInk.opacity(0.2))
                        Capsule().fill(.themeAccent).frame(width: 30)
                    }
                    .frame(height: 3)
                    ThemeSymbol("play.fill")
                        .themeFont(.body, size: 8)
                        .foregroundStyle(.themeInk)
                        .frame(width: 20, height: 14)
                        .themePlatter(0.14, in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .frame(width: 116, alignment: .leading)
            .background { surface(notch) }
            .clipShape(notch)
            .environment(\.theme, theme)
            .environment(\.colorScheme, theme.appearance.colorScheme)
        }
        .frame(height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder private func surface(_ notch: some Shape) -> some View {
        if theme.surface.kind == .glass, let pattern = theme.surface.pattern {
            // La Gravisterie's glass: its own color, veiled thin, with contour lines in its pattern's color.
            notch.fill(theme.surface.color.color.opacity(0.72))
                .overlay {
                    Canvas { context, size in
                        for ring in 1...4 {
                            let inset = CGFloat(ring) * 9
                            let rect = CGRect(x: -inset * 0.4, y: -inset * 0.2, width: size.width + inset * 0.8, height: size.height * 1.3 + inset)
                                .insetBy(dx: inset, dy: inset * 0.7)
                            context.stroke(
                                Path(ellipseIn: rect), with: .color(pattern.color.color.opacity(0.28)), lineWidth: 0.7)
                        }
                    }
                    .clipShape(notch)
                }
                .overlay(notch.stroke(theme.color(.ink).opacity(0.28), lineWidth: 0.75))
        } else if theme.surface.kind == .glass {
            notch.fill(.white.opacity(0.28)).overlay(notch.stroke(.white.opacity(0.7), lineWidth: 0.75))
        } else {
            notch.fill(theme.surface.color.color)
        }
    }
}

/// A theme's accents as swatches, the picked one ringed.
private struct AccentPicker: View {
    let choices: [ThemeColor]
    let picked: String?
    let pick: (String?) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                let selected = choice.text == picked
                Button {
                    pick(choice.text)
                } label: {
                    Circle()
                        .fill(choice.color)
                        .frame(width: 18, height: 18)
                        .padding(3)
                        .overlay(Circle().strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Couleur \(index + 1) sur \(choices.count)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// Where the notch shows: every display or just one, and what a display without a notch gets.
private struct DisplaysPage: View {
    @Bindable var preferences: NotchPreferences
    @State private var screens = NSScreen.screens.filter { !$0.hasNotch }

    var body: some View {
        SettingsPage(page: .displays) {
            Section {
                Toggle(isOn: $preferences.showOnAllDisplays) {
                    Text("Afficher sur tous les écrans")
                    Text("Sinon, Gravisterie Island utilise l'écran intégré ou l'écran principal.")
                }
            }
            Section {
                ForEach(screens, id: \.uuid) { screen in
                    Picker(
                        screen.localizedName,
                        selection: Binding(
                            get: { preferences.notchlessStyle(for: screen.uuid) },
                            set: { preferences.setNotchlessStyle($0, for: screen.uuid) })
                    ) {
                        ForEach(NotchlessStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if screens.isEmpty {
                    Text("Aucun écran connecté").foregroundStyle(.secondary)
                }
            } header: {
                Text("Écrans sans encoche")
            } footer: {
                Text(
                    "Chacun reçoit une encoche à la hauteur de la barre des menus, ou une pastille flottante"
                        + "\(screens.isEmpty ? ", à choisir ici quand un écran est connecté" : "")."
                )
                .foregroundStyle(.secondary)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) {
            _ in screens = NSScreen.screens.filter { !$0.hasNotch }
        }
    }
}

/// Live activities that belong to no tab: volume, battery, and accessories.
private struct ActivitiesPage: View {
    @Bindable var preferences: NotchPreferences
    @State private var trusted = VolumeKeyTap.isTrusted

    var body: some View {
        SettingsPage(page: .activities) {
            Section("Volume") {
                Toggle("Afficher les changements de volume", isOn: $preferences.showsVolume)
                #if !APP_STORE  // the App Sandbox allows neither the volume-key tap nor the accessory monitor
                    // A closure, not a method reference: see GeneralPage.
                    let replaces = Binding(
                        get: { preferences.replacesVolumeDisplay }, set: { setReplacesVolumeDisplay($0) })
                    Toggle(isOn: replaces) {
                        Text("Remplacer l'affichage du volume de macOS")
                        Text("Intercepte les touches de volume. Demande l'accès Accessibilité.")
                    }
                    .disabled(!preferences.showsVolume)
                    if preferences.replacesVolumeDisplay, !trusted {
                        LabeledContent("Accessibilité") {
                            Button("Ouvrir les réglages d'accessibilité") {
                                NSWorkspace.shared.open(.privacySettings("Privacy_Accessibility"))
                            }
                        }
                    }
                #endif
            }
            Section("Batterie") {
                Toggle("Afficher la charge et la batterie", isOn: $preferences.showsBattery)
                #if !APP_STORE
                    Toggle(isOn: $preferences.showsAccessoryBattery) {
                        Text("Afficher la batterie d'un accessoire Bluetooth à la connexion")
                        Text("Expérimental : claviers, souris et trackpads Apple.")
                    }
                #endif
            }
        }
        .onAppear { trusted = VolumeKeyTap.isTrusted }
    }

    private func setReplacesVolumeDisplay(_ replaces: Bool) {
        preferences.replacesVolumeDisplay = replaces
        trusted = VolumeKeyTap.isTrusted
        if replaces, !trusted { VolumeKeyTap.requestTrust() }
    }
}

/// Click, then press the new shortcut; Escape cancels and Delete clears it. The shortcut stops
/// working while recording, so pressing the current one records it rather than opening the notch.
private struct ShortcutRecorder: View {
    @Binding var shortcut: KeyShortcut?
    let hotKey: HotKey
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(monitor != nil ? "Tape le raccourci…" : shortcut?.display ?? "Enregistrer un raccourci") {
                monitor == nil ? record() : stop()
            }
            .help(monitor != nil ? "Échap annule, Suppr efface" : "Clique, puis tape un nouveau raccourci")
            if shortcut != nil, monitor == nil {
                Button("Effacer") { shortcut = nil }
            }
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        hotKey.isPaused = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                let plain = event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
                switch Int(event.keyCode) {
                case kVK_Escape where plain:
                    stop()
                case kVK_Delete where plain, kVK_ForwardDelete where plain:
                    shortcut = nil
                    stop()
                default:
                    guard let recorded = KeyShortcut(event: event) else {
                        NSSound.beep()  // needs Command, Option, or Control
                        return
                    }
                    shortcut = recorded
                    stop()
                }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hotKey.isPaused = false
    }
}

/// The app, its version and updates, then asks for a star and for help, in the icon's coral and peach.
private struct AboutSettings: View {
    let updater: Updater

    static let coral = Color(red: 0.93, green: 0.30, blue: 0.24)
    static let peach = Color(red: 0.95, green: 0.50, blue: 0.22)

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .background {
                    Circle()
                        .fill(LinearGradient(colors: [Self.coral, Self.peach], startPoint: .top, endPoint: .bottom))
                        .blur(radius: 26)
                        .opacity(0.45)
                }
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                (Text("I") + Text("Love").foregroundStyle(Self.coral) + Text("Encoche"))
                    .font(.system(.title, design: .rounded).bold())
                Text("Version \(Updater.version)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            #if !APP_STORE  // the App Store updates its edition
                if updater.sourceDirectory != nil {
                    Button(
                        updater.state == .updating ? "Mise à jour…" : "Recompiler Gravisterie Island", action: updater.updateFromSource
                    )
                    .disabled(updater.state == .updating)
                    if updater.state == .failed {
                        Button("Échec de la mise à jour. Voir le journal", action: updater.showLog).buttonStyle(.link)
                    }
                    Text("Recompile depuis les sources de ce Mac et relance.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Voir les versions officielles…", action: updater.checkForUpdates)
                }
            #endif
            AboutCard(url: Links.repository, glow: Self.coral) {
                HStack(spacing: 12) {
                    Image(systemName: "star.fill").font(.title)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mettre une étoile sur GitHub").font(.headline)
                        Text("Cela aide d'autres utilisateurs à la découvrir.").font(.callout).opacity(0.9)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").font(.callout.bold())
                }
                .foregroundStyle(.white)
                .padding(14)
                .background(
                    LinearGradient(colors: [Self.coral, Self.peach], startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            HStack(spacing: 10) {
                AboutTile(
                    title: "Contribute", detail: "Good first issues", symbol: "chevron.left.forwardslash.chevron.right",
                    tint: .blue, url: Links.contributing)
                AboutTile(
                    title: "Report a Bug", detail: "Or ask for a feature", symbol: "ladybug.fill", tint: .orange,
                    url: Links.newIssue)
                #if !APP_STORE  // the App Store takes no outside payments (3.1.1)
                    AboutTile(
                        title: "Sponsor", detail: "Fuel the next one", symbol: "heart.fill", tint: .pink,
                        url: Links.sponsor)
                #endif
            }
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                Text("Licence MIT. Tout reste local : ni compte ni télémétrie.").foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    Link("Confidentialité", destination: Links.privacy)
                    Link("Remerciements", destination: Links.acknowledgements)
                }
            }
            .font(.caption)
        }
        .padding()
        .frame(maxWidth: .infinity)
    }
}

/// One of the About tab's links: a card that lifts its glow under the pointer.
private struct AboutCard<Content: View>: View {
    let url: URL
    let glow: Color
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Link(destination: url) { content }
            .buttonStyle(.plain)
            .compositingGroup()  // one shadow for the card, not one per label
            .shadow(color: glow.opacity(hovering ? 0.45 : 0.15), radius: hovering ? 10 : 4, y: 2)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: hovering)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isLink)
    }
}

private struct AboutTile: View {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color
    let url: URL

    var body: some View {
        AboutCard(url: url, glow: tint) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.15), in: Circle())
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.25)))
        }
    }
}
