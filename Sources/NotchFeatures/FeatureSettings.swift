// SPDX-License-Identifier: MIT
import SwiftUI

// Per-feature settings, shown under each feature's toggle in the Settings window.

extension MediaFeature {
    public var settingsView: some View {
        @Bindable var media = self
        return Group {
            Toggle("Annoncer les changements de morceau", isOn: $media.announcesTracks)
            Toggle(isOn: $media.showsInClosedNotch) {
                Text("Afficher la lecture dans l'encoche fermée")
                Text("La pochette et le titre restent visibles pendant la lecture et une minute après la pause.")
            }
            Toggle(isOn: $media.waveformFollowsAudio) {
                Text("La forme d'onde suit la musique")
                Text(
                    "Écoute la sortie audio quand Médias est ouvert. L'analyse se fait sur ce "
                        + "Mac, sans enregistrement. macOS demande l'autorisation la première fois.")
            }
        }
    }
}

extension CalendarFeature {
    public var settingsView: some View {
        @Bindable var calendar = self
        return Group {
            AccessRow(access: calendar.access, pane: "Privacy_Calendars", request: calendar.requestAccess)
            Toggle("Afficher les événements sur toute la journée", isOn: $calendar.showsAllDay)
            Toggle(isOn: $calendar.showsTasks) {
                Text("Afficher les rappels du jour")
                Text("Liste les rappels du jour ou en retard sous tes événements.")
            }
            Toggle(isOn: $calendar.countsDownToMeetings) {
                Text("Compte à rebours des réunions")
                Text(
                    "Cinq minutes avant une réunion Zoom, Google Meet, Teams, Webex, Whereby, Jitsi ou "
                        + "FaceTime, l'encoche affiche un compte à rebours. Rejoins depuis l'onglet Calendrier.")
            }
        }
        .onAppear(perform: calendar.refreshAccess)
    }
}

extension TasksFeature {
    public var settingsView: some View {
        @Bindable var tasks = self
        return Group {
            AccessRow(access: tasks.access, pane: "Privacy_Reminders", request: tasks.requestAccess)
            Picker("Liste", selection: $tasks.listID) {
                Text("Toutes les listes").tag(String?.none)
                ForEach(tasks.lists) { list in
                    Text(list.title).tag(String?.some(list.id))
                }
            }
            .help("Les nouveaux rappels vont dans cette liste, ou dans la liste par défaut.")
            Toggle("Grouper par liste plutôt que par échéance", isOn: $tasks.groupsByList)
            Toggle(isOn: $tasks.alertsAtDueTime) {
                Text("Alerte à l'heure prévue")
                Text("Les nouveaux rappels avec une heure ont une alerte sur tous tes appareils.")
            }
            Toggle(isOn: $tasks.alertsInNotch) {
                Text("Afficher les rappels dus dans l'encoche")
                Text("À l'heure prévue, l'encoche propose Terminé et Reporter.")
            }
            Picker("Durée à réserver", selection: $tasks.blockMinutes) {
                ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                    Text("\(minutes) minutes").tag(minutes)
                }
            }
            .help("Durée de l'événement créé pour un rappel.")
        }
        .onAppear {
            tasks.refreshAccess()
            tasks.loadLists()
        }
    }
}

extension NotesFeature {
    public var settingsView: some View {
        NotesSettings(notes: self)
    }
}

private struct NotesSettings: View {
    @Bindable var notes: NotesFeature

    var body: some View {
        Group {
            LabeledContent {
                HStack {
                    Button("Choisir\u{2026}", action: chooseFolder)
                    if notes.usesCustomFolder {
                        Button("Dossier par défaut") { notes.useDefaultFolder() }
                    }
                }
            } label: {
                Text("Folder: \(notes.usesCustomFolder ? notes.directory.lastPathComponent : "On this Mac")")
                Text(
                    "Choisis un dossier iCloud Drive pour retrouver tes notes sur "
                        + "iPhone. Les notes de ce Mac y sont déplacées.")
            }
            Picker("Trier les notes par", selection: $notes.sort) {
                ForEach(NoteSort.allCases) { sort in Text(sort.name).tag(sort) }
            }
            Toggle(isOn: $notes.quickNoteShortcut) {
                Text("Contrôle-Option-N crée une note")
                Text("Ouvre les notes depuis n'importe quelle app.")
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Utiliser ce dossier"
        panel.message = "Choisis où Gravisterie Island range tes notes."
        let iCloudDrive = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: iCloudDrive.path) { panel.directoryURL = iCloudDrive }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        notes.chooseFolder(url)
    }
}

/// EventKit access at a glance, with the next step when it isn't allowed.
private struct AccessRow: View {
    let access: EventAccess
    let pane: String
    let request: () -> Void

    var body: some View {
        LabeledContent("Accès") {
            switch access {
            case .granted:
                Label("Autorisé", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .notDetermined:
                Button("Continuer", action: request)  // App Review 5.1.1(iv): not "Allow"
            case .denied:
                Button("Ouvrir la confidentialité") { NSWorkspace.shared.open(.privacySettings(pane)) }
            }
        }
    }
}

extension ShortcutsFeature {
    public var settingsView: some View {
        ShortcutsSettings(shortcuts: self)
    }
}

extension ClipboardFeature {
    public var settingsView: some View { ClipboardSettings(clipboard: self) }
}

private struct ClipboardSettings: View {
    let clipboard: ClipboardFeature

    var body: some View {
        Group {
            // A closure, not a method reference: see the app's GeneralSettings.
            Toggle(
                isOn: Binding(
                    get: { clipboard.isRecording },
                    set: { $0 ? clipboard.startRecording() : clipboard.stopRecording() })
            ) {
                Text("Garder l'historique des copies")
                Text(
                    "Looks at the clipboard twice a second while it's on. Skips passwords, anything marked private, "
                        + "and copies from password managers. Kept on this Mac only.")
            }
            if clipboard.isRecording, clipboard.access != .allowed {
                LabeledContent("Paste from other apps") {
                    Button("Ouvrir la confidentialité") { NSWorkspace.shared.open(.privacySettings("Privacy_Pasteboard")) }
                }
            }
            Toggle(isOn: Binding(get: { clipboard.announcesCopies }, set: { clipboard.announcesCopies = $0 })) {
                Text("Annoncer chaque copie dans l'île")
                Text("Un court message sous la caméra quand une copie rejoint l'historique.")
            }
            .disabled(!clipboard.isRecording)
            Toggle(isOn: Binding(get: { clipboard.soundsCopies }, set: { clipboard.soundsCopies = $0 })) {
                Text("Jouer un son à chaque copie")
                Text("Confirme que la copie est bien dans l'historique.")
            }
            .disabled(!clipboard.isRecording)
            Picker(
                selection: Binding(get: { clipboard.copySoundChoice }, set: {
                    clipboard.copySoundChoice = $0
                    $0.play()
                })
            ) {
                ForEach(CopySound.allCases) { Text($0.title).tag($0) }
            } label: {
                Text("Son de la copie")
                Text("Par défaut, le son d'alerte choisi dans Réglages Système › Son.")
            }
            .disabled(!clipboard.isRecording || !clipboard.soundsCopies)
            Picker(
                selection: Binding(get: { clipboard.imageFileChoice }, set: { clipboard.imageFileChoice = $0 })
            ) {
                Text("L'image").tag(ImageFileChoice.image)
                Text("Le fichier").tag(ImageFileChoice.file)
            } label: {
                Text("Clic sur un fichier image")
                Text("Ce qu'un clic recopie ; les deux boutons restent sur la carte.")
            }
            LabeledContent(clipboard.items.count == 1 ? "1 item" : "\(clipboard.items.count) items") {
                Button("Effacer l'historique", role: .destructive, action: clipboard.clear)
                    .disabled(clipboard.items.allSatisfy(\.favorite))
            }
            .help("Les favoris sont conservés.")
        }
        .onAppear(perform: clipboard.refreshAccess)
    }
}

extension NetworkFeature {
    public var settingsView: some View { NetworkSettings(network: self) }
}

private struct NetworkSettings: View {
    @Bindable var network: NetworkFeature
    @State private var confirmsClear = false

    var body: some View {
        Group {
            Picker(selection: $network.closedNotch) {
                ForEach(NetworkFeature.ClosedNotch.allCases) { Text($0.title).tag($0) }
            } label: {
                Text("Afficher le débit près de l'encoche")
                Text(
                    "Beside the closed notch. While Downloading shows it once a download or upload runs at 1 MB/s or "
                        + "more for a few seconds, says how much it moved when it's done, and hides again; it checks "
                        + "every 3 seconds. Always reads the speed every second. Never shows nothing there, and reads "
                        + "the speed only while the tab is open.")
            }
            LabeledContent {
                Button("Effacer l'historique\u{2026}", role: .destructive) { confirmsClear = true }
                    .disabled(network.lifetime.total == 0)
            } label: {
                Text("Historique")
                Text(
                    "\(NetworkFeature.bytes(network.lifetime.down)) down and \(NetworkFeature.bytes(network.lifetime.up)) "
                        + "up, kept by the hour on this Mac. NetSpeed's history comes along the first time.")
            }
            .confirmationDialog("Clear the network history?", isPresented: $confirmsClear) {
                Button("Effacer l'historique", role: .destructive, action: network.clearHistory)
            } message: {
                Text("Every hour recorded so far is deleted. This can't be undone.")
            }
        }
        .onAppear(perform: network.refreshTotals)
    }
}

extension PrompterFeature {
    public var settingsView: some View {
        @Bindable var prompter = self
        return Group {
            Toggle(isOn: $prompter.hidesFromScreenSharing) {
                Text("Hide from screen sharing while reading")
                Text(
                    "Calls and screen recordings leave the notch out while a script is up. Not every app "
                        + "respects this, so check yours before you rely on it.")
            }
            LabeledContent {
                Text("⌃⌥P")
            } label: {
                Text("Pause and resume")
                Text("From any app, while a script is up.")
            }
        }
    }
}

extension ShelfFeature {
    public var settingsView: some View {
        LabeledContent(items.count == 1 ? "1 item on the shelf" : "\(items.count) items on the shelf") {
            Button("Vider l'étagère", role: .destructive, action: removeAll).disabled(items.isEmpty)
        }
    }
}

private struct ShortcutsSettings: View {
    @Bindable var shortcuts: ShortcutsFeature

    var body: some View {
        Group {
            if shortcuts.shortcuts.isEmpty {
                Text("Les raccourcis créés dans l'app Raccourcis apparaissent ici.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(shortcuts.shortcuts, id: \.self) { name in
                    Toggle(
                        name,
                        isOn: Binding(
                            get: { !shortcuts.hidden.contains(name) },
                            set: { shown in
                                if shown { shortcuts.hidden.remove(name) } else { shortcuts.hidden.insert(name) }
                            }))
                }
            }
        }
        .onAppear(perform: shortcuts.refresh)
    }
}
