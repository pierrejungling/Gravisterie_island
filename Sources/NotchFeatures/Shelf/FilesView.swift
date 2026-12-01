// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import NotchTheme
import SwiftUI

/// The files kept for good, filed by group. A click copies the chosen version, a drag takes it into
/// another app, and the menu on a row picks which version that is. Files dropped on the notch from
/// elsewhere wait in the tray beside, as before.
struct FilesView: View {
    @Bindable var store: FileStore
    /// How many files wait in the tray, and how to show it.
    let dropped: Int
    let showDropped: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What was just copied, shown as such for a moment: a file's id or a group's name.
    @State private var copied: String?
    /// The group shown alone; empty for all of them.
    @AppStorage("shelf.fileGroup") private var only = ""
    /// Versions to drop when the edit is saved.
    @State private var removing: Set<String> = []

    var body: some View {
        VStack(spacing: 6) {
            if store.draft != nil {
                editor
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
            if store.files.isEmpty, store.draft == nil {
                VStack(spacing: 8) {
                    Image(systemName: "folder.badge.plus").font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.themeSecondary)
                    Text("Tes fichiers à portée de clic").themeFont(.display, size: 14, weight: .bold)
                    Text("Logos, documents : dépose-les ici une fois, puis copie-les ou glisse-les où tu veux.")
                        .themeFont(.body, size: 11)
                        .foregroundStyle(.themeSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let named = store.groups.filter { !$0.isEmpty }
                if named.count > 1, store.draft == nil { groupFilter(named) }
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(named.contains(only) ? [only] : store.groups, id: \.self) { group($0) }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.never)
                .fadingEdges(.vertical, length: 8)
            }
            if store.draft == nil {
                HStack(spacing: 6) {
                    ShelfChip(symbol: "plus", title: "Ajouter un fichier", prominent: true) { open(.init()) }
                    ShelfChip(symbol: "tray", title: dropped == 0 ? "Dépôt rapide" : "Dépôt rapide · \(dropped)") {
                        showDropped()
                    }
                    Spacer(minLength: 0)
                }
                .padding(.trailing, 14)  // clear of the resize grip
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !OutgoingDrag.isActive, !files.isEmpty else { return false }
            var draft = store.draft ?? .init()
            draft.added += files.filter { !draft.added.contains($0) }
            open(draft)
            return true
        }
    }

    /// One group at a time, when the library holds several.
    private func groupFilter(_ groups: [String]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach([""] + groups, id: \.self) { name in
                    let chosen = name.isEmpty ? !groups.contains(only) : only == name
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.24, bounce: 0.1)) { only = name }
                    } label: {
                        Text(name.isEmpty ? "Tout" : name)
                            .themeFont(.body, size: 11, weight: chosen ? .semibold : .medium)
                            .padding(.horizontal, 10)
                            .frame(height: 22)
                            .foregroundStyle(chosen ? ThemeStyle.themeAccent : .themeInk.opacity(0.65))
                            .background { Capsule().fill(.themeInk.opacity(chosen ? 0.12 : 0.04)) }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PlayerPressStyle(diameter: 0))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.never)
    }

    private func open(_ draft: FileStore.Draft) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.12)) { store.draft = draft }
    }

    private func close() {
        removing = []
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { store.draft = nil }
    }

    private func group(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !name.isEmpty {
                Text(name.uppercased())
                    .tracking(0.8)
                    .themeFont(.display, size: 10.5, weight: .bold)
                    .foregroundStyle(.themeSecondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 6)], spacing: 6) {
                ForEach(store.files(in: name)) { row($0) }
            }
        }
    }

    private func row(_ file: ShelfFile) -> some View {
        let done = copied == file.id.uuidString
        let version = store.current(file)
        let url = store.url(version, of: file)
        // The picture comes from the chosen version, else from any version that can be drawn.
        let picture = ([version] + file.versions).lazy
            .compactMap { FilePreview.thumbnail(store.url($0, of: file).path, pixels: 160) }.first
        return HStack(spacing: 4) {
            HStack(spacing: 9) {
                CopyTile(
                    picture: picture, symbol: "doc", done: done, whole: true, size: CGSize(width: 64, height: 46))
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.title).themeFont(.body, size: 12, weight: .semibold).lineLimit(2)
                    Text(done ? "Copié" : Self.detail(url))
                        .themeFont(.body, size: 10)
                        .foregroundStyle(done ? ThemeStyle.themeAccent : .themeSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .dragOut(help: "Clic : copier · glisser : déposer ailleurs\n\(version)", payloads: { [.file(url)] }) {
                copy(file)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { copy(file) }
            if file.versions.count > 1 { versionMenu(file, version) }
            ShelfIconButton(symbol: "pencil", label: "Modifier \(file.title)") {
                removing = []
                open(.init(id: file.id, title: file.title, group: file.group))
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: 56)
        .copySurface(done: done)
        .contextMenu {
            ForEach(file.versions, id: \.self) { name in
                Button("Copier en \(FileStore.label(name, among: file.versions))") { copy(file, version: name) }
            }
            Divider()
            Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Monter") { store.move(file, by: -1) }
            Button("Descendre") { store.move(file, by: 1) }
            Divider()
            Button("Mettre à la corbeille", role: .destructive) { store.remove(file) }
        }
    }

    private func versionMenu(_ file: ShelfFile, _ version: String) -> some View {
        Menu {
            Picker(
                "Version",
                selection: Binding(get: { version }, set: { store.choose($0, for: file) })
            ) {
                ForEach(file.versions, id: \.self) { name in
                    Text(FileStore.label(name, among: file.versions)).tag(name)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(URL(filePath: version).pathExtension.uppercased())
                .themeFont(.body, size: 10, weight: .bold)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background { Capsule().fill(.themeInk.opacity(0.1)) }
        .help("Choisir la version à copier et à glisser")
    }

    private var editor: some View {
        let binding = Binding(get: { store.draft ?? .init() }, set: { store.draft = $0 })
        let draft = binding.wrappedValue
        let existing = store.files.first { $0.id == draft.id }
        let kept = (existing?.versions ?? []).filter { !removing.contains($0) }
        let valid = !kept.isEmpty || !draft.added.isEmpty
        let others = store.groups.filter { !$0.isEmpty && $0 != draft.group }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ShelfField(placeholder: "Titre (ex. Logo carré)", text: binding.title)
                ShelfField(placeholder: "Groupe (facultatif)", text: binding.group)
                    .frame(maxWidth: 170)
                if !others.isEmpty {
                    Menu {
                        ForEach(others, id: \.self) { name in Button(name) { store.draft?.group = name } }
                    } label: {
                        Image(systemName: "folder")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Choisir un groupe existant")
                }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(kept, id: \.self) { name in
                        ShelfChip(symbol: "xmark", title: name) { removing.insert(name) }
                    }
                    ForEach(draft.added, id: \.self) { url in
                        ShelfChip(symbol: "xmark", title: url.lastPathComponent) {
                            store.draft?.added.removeAll { $0 == url }
                        }
                    }
                    ShelfChip(symbol: "plus", title: "Choisir…", perform: chooseFiles)
                    if !valid {
                        Text("ou dépose les fichiers ici").themeFont(.body, size: 10).foregroundStyle(.themeSecondary)
                    }
                }
            }
            .scrollIndicators(.never)
            HStack(spacing: 6) {
                if let existing {
                    ShelfIconButton(symbol: "trash", label: "Mettre à la corbeille") {
                        store.remove(existing)
                        close()
                    }
                }
                Spacer(minLength: 0)
                ShelfChip(symbol: "xmark", title: "Annuler") { close() }
                ShelfChip(symbol: "checkmark", title: "Enregistrer", prominent: valid, perform: commit)
                    .disabled(!valid)
                    .opacity(valid ? 1 : 0.5)
            }
        }
        .padding(8)
        .background { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.themeInk.opacity(0.05)) }
        .onExitCommand(perform: close)
    }

    /// The notch closes while the file window has the pointer; the draft waits for it to reopen.
    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choisis les fichiers (toutes les versions d'un même logo, par exemple), puis rouvre l'île."
        panel.level = .modalPanel
        NSApp.activate()
        panel.begin { [store] response in
            MainActor.assumeIsolated {
                guard response == .OK, store.draft != nil else { return }
                store.draft?.added += panel.urls.filter { store.draft?.added.contains($0) == false }
            }
        }
    }

    private func commit() {
        guard let draft = store.draft,
            store.save(title: draft.title, group: draft.group, adding: draft.added, removing: removing, id: draft.id)
        else { return }
        close()
    }

    private func copy(_ file: ShelfFile, version: String? = nil) {
        store.copy(file, version: version)
        let key = file.id.uuidString
        copied = key
        Task {
            try? await Task.sleep(for: copiedDuration)
            if copied == key { copied = nil }
        }
    }

    /// "PNG · 84 Ko".
    static func detail(_ url: URL) -> String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        guard let size else { return "Introuvable" }
        return "\(url.pathExtension.uppercased()) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))"
    }
}
