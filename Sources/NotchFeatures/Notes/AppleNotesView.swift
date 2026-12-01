// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// Apple's notes in the tab: the list on the left, the open note on the right.
struct AppleNotesView: View {
    let feature: NotesFeature
    @Bindable var apple: AppleNotes

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editing: Bool
    /// An editable note shown as a page, with its links to click.
    @State private var previewing = false
    @Namespace private var selection

    var body: some View {
        Group {
            if apple.denied {
                invitation(
                    "lock", "Autorise l'accès à Notes",
                    "Réglages Système › Confidentialité et sécurité › Automatisation : active Notes sous Gravisterie Island.",
                    "Ouvrir les réglages"
                ) { NSWorkspace.shared.open(.privacySettings("Privacy_Automation")) }
            } else if !apple.connected {
                invitation(
                    "note.text", "Tes notes Apple dans l'île",
                    "Lecture, modification et nouvelles notes, synchronisées par iCloud. macOS va demander ton accord.",
                    apple.loading ? "Connexion…" : "Connecter Notes"
                ) { Task { await apple.refresh() } }
            } else {
                HStack(spacing: 10) {
                    list.frame(width: 190)
                    page.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .takesKeyboard(editing)
        .task {
            if apple.connected { await apple.refresh() }
        }
        .onChange(of: feature.wantsEditorFocus, initial: true) { _, wants in
            guard wants, apple.connected else { return }
            feature.editorTookFocus()
            Task {
                await apple.newNote()
                editing = true
            }
        }
        .onDisappear { Task { await apple.flush() } }
    }

    private func invitation(
        _ symbol: String, _ title: String, _ message: String, _ action: String, perform: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(.themeSecondary)
            Text(title).themeFont(.display, size: 14, weight: .bold)
            Text(message).themeFont(.body, size: 11).foregroundStyle(.themeSecondary).multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            HStack(spacing: 6) {
                ShelfChip(symbol: "checkmark", title: action, prominent: true, perform: perform)
                ShelfChip(symbol: "internaldrive", title: "Notes de ce Mac") { feature.usesApple = false }
            }
            if let problem = apple.problem {
                Text(problem).themeFont(.body, size: 11).foregroundStyle(.orange)
            }
        }
        .padding(12)
    }

    private var list: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ShelfField(placeholder: "Rechercher", text: $apple.search)
                ShelfIconButton(symbol: "square.and.pencil", label: "Nouvelle note", perform: compose)
                Menu {
                    Button("Actualiser") { Task { await apple.refresh() } }
                    Button("Voir les notes de ce Mac") { feature.usesApple = false }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 20)
                .accessibilityLabel("Options")
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(apple.visible) { row($0) }
                }
            }
            .scrollIndicators(.never)
            .fadingEdges(.vertical, length: 8)
            if apple.loading {
                Text("Actualisation…").themeFont(.body, size: 10).foregroundStyle(.themeSecondary)
            }
        }
    }

    private func row(_ note: AppleNote) -> some View {
        let chosen = apple.open?.id == note.id
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                editing = false
                previewing = false
            }
            Task { await apple.choose(note) }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if note.locked { Image(systemName: "lock.fill").font(.system(size: 8)) }
                    Text(note.name.isEmpty ? "Sans titre" : note.name)
                        .themeFont(.body, size: 12, weight: .semibold)
                        .lineLimit(1)
                }
                Text("\(Self.when(note.modified)) · \(note.folder)")
                    .themeFont(.body, size: 10)
                    .foregroundStyle(.themeSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background { if chosen { shape.fill(.themeInk.opacity(0.12)) } }
            .contentShape(shape)
        }
        .buttonStyle(RowGive())
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder private var page: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        if let note = apple.open {
            VStack(spacing: 6) {
                if let reason = note.readOnlyReason {
                    banner("eye", reason, tint: .secondary)
                    if note.body.isEmpty {
                        ScrollView {
                            Text(note.draft).themeFont(.body, size: 12.5)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .padding(10)
                        }
                        .background { shape.fill(.themeInk.opacity(0.05)) }
                    } else {
                        sheet(note.body, key: note.id ?? "", shape: shape)
                    }
                    if !note.attachments.isEmpty { attachments(note.attachments) }
                } else if previewing, let format = note.format {
                    sheet(format.html(for: note.draft), key: note.id ?? "new", shape: shape)
                } else {
                    if apple.saving == .conflict {
                        banner("exclamationmark.triangle", "Modifiée ailleurs entre-temps : rien n'a été écrasé.")
                        HStack(spacing: 6) {
                            ShelfChip(symbol: "square.and.pencil", title: "Garder mon texte en nouvelle note") {
                                Task { await apple.keepAsNewNote() }
                            }
                            ShelfChip(symbol: "arrow.clockwise", title: "Reprendre celle de Notes") {
                                Task { await apple.reload() }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    TextEditor(text: Binding(get: { apple.open?.draft ?? "" }, set: { apple.type($0) }))
                        .focused($editing)
                        .themeFont(.body, size: 12.5)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background { shape.fill(.themeInk.opacity(0.05)) }
                        // A fresh editor for each note, so Undo never brings one note into another.
                        .id(note.id ?? "new")
                        .onTapGesture { editing = true }
                }
                HStack(spacing: 6) {
                    Text(apple.problem ?? status(note))
                        .themeFont(.body, size: 10)
                        .foregroundStyle(apple.problem == nil ? AnyShapeStyle(ThemeStyle.themeSecondary) : AnyShapeStyle(Color.orange))
                        .contentTransition(.opacity)
                    Spacer(minLength: 0)
                    if note.format != nil, note.id != nil {
                        ShelfChip(
                            symbol: previewing ? "pencil" : "eye", title: previewing ? "Modifier" : "Aperçu"
                        ) {
                            editing = false
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { previewing.toggle() }
                        }
                    }
                    if note.id != nil {
                        ShelfChip(symbol: "arrow.up.forward.app", title: "Ouvrir dans Notes") {
                            Task { await apple.showInNotes() }
                        }
                    }
                }
                .padding(.trailing, 14)  // clear of the resize grip
                .animation(.easeOut(duration: 0.18), value: apple.saving)
            }
        } else {
            VStack(spacing: 8) {
                Text(apple.problem ?? "Choisis une note, ou crées-en une.")
                    .themeFont(.body, size: 11.5)
                    .foregroundStyle(.themeSecondary)
                ShelfChip(symbol: "square.and.pencil", title: "Nouvelle note", prominent: true, perform: compose)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func sheet(_ body: String, key: String, shape: some Shape) -> some View {
        AppleNoteWebView(
            document: AppleNotePage.document(
                body, ink: theme.appearance == .dark ? "#f2efec" : "#1c1a18", accent: "#ff6a4d")
        )
        .id(key)
        .background { shape.fill(.themeInk.opacity(0.05)) }
        .clipShape(shape)
        .transition(.opacity)
    }

    /// What the page can't hold: a link's card opens in the browser, anything else in Notes.
    private func attachments(_ carried: [AppleAttachment]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                ForEach(Array(carried.enumerated()), id: \.offset) { _, one in
                    let link = one.url.flatMap(URL.init(string:)).flatMap { AppleNotePage.opens($0) ? $0 : nil }
                    ShelfChip(
                        symbol: link == nil ? "paperclip" : "link",
                        title: String((one.name ?? link?.host() ?? "Pièce jointe").prefix(34))
                    ) {
                        if let link {
                            NSWorkspace.shared.open(link)
                        } else {
                            Task { await apple.showInNotes() }
                        }
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .frame(height: 26)
    }

    private func banner(_ symbol: String, _ text: String, tint: Color = .orange) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
            Text(text).themeFont(.body, size: 10.5).lineLimit(2)
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
    }

    private func status(_ note: OpenAppleNote) -> String {
        switch apple.saving {
        case .pending: "Modifications en attente"
        case .saving: "Enregistrement dans Notes…"
        case .saved: "Enregistré dans Notes"
        case .conflict: "Non enregistré"
        case .clean: note.id == nil ? "La première ligne sert de titre" : ""
        }
    }

    private func compose() {
        Task {
            await apple.newNote()
            editing = true
        }
    }

    static func when(_ seconds: Double) -> String {
        let date = Date(timeIntervalSince1970: seconds)
        let french = Locale(identifier: "fr_BE")
        if Calendar.current.isDateInToday(date) {
            return date.formatted(.dateTime.hour().minute().locale(french))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(french))
    }
}
