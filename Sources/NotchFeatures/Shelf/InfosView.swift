// SPDX-License-Identifier: MIT
import NotchTheme
import SwiftUI

/// The infos, filed by group. A click copies one and the notch stays open for the next, with the
/// same "copied" as the links; each can also be dragged into another app, edited, or removed.
struct InfosView: View {
    let store: InfoStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var form: Form?
    /// What was just copied, shown as such for a moment: an info's id or a group's name.
    @State private var copied: String?

    struct Form: Equatable {
        var id: ShelfInfo.ID?
        var title = ""
        var value = ""
        var group = ""
    }

    var body: some View {
        VStack(spacing: 6) {
            if form != nil {
                editor
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
            if store.infos.isEmpty, form == nil {
                VStack(spacing: 8) {
                    Image(systemName: "text.badge.checkmark").font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.themeSecondary)
                    Text("Tes infos à portée de clic").themeFont(.display, size: 14, weight: .bold)
                    Text("TVA, compte en banque, adresse : ajoute-les une fois, recopie-les quand tu en as besoin.")
                        .themeFont(.body, size: 11)
                        .foregroundStyle(.themeSecondary)
                        .multilineTextAlignment(.center)
                    addButton
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(store.groups, id: \.self) { group($0) }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.never)
                .fadingEdges(.vertical, length: 8)
                if form == nil {
                    HStack {
                        addButton
                        Spacer(minLength: 0)
                    }
                    .padding(.trailing, 14)  // clear of the resize grip
                }
            }
        }
    }

    private var addButton: some View {
        ShelfChip(symbol: "plus", title: "Ajouter une info", prominent: true) { open(Form()) }
    }

    private func open(_ new: Form) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.12)) { form = new }
    }

    private func close() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { form = nil }
    }

    private func group(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !name.isEmpty {
                HStack(spacing: 8) {
                    Text(name.uppercased())
                        .tracking(0.8)
                        .themeFont(.display, size: 10.5, weight: .bold)
                        .foregroundStyle(.themeSecondary)
                    if store.infos(in: name).count > 1 {
                        ShelfChip(
                            symbol: copied == name ? "checkmark" : "doc.on.doc",
                            title: copied == name ? "Copiés" : "Tout copier"
                        ) {
                            store.copy(group: name)
                            flash(name)
                        }
                    }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 6)], spacing: 6) {
                ForEach(store.infos(in: name)) { row($0) }
            }
        }
    }

    private func row(_ info: ShelfInfo) -> some View {
        let done = copied == info.id.uuidString
        return HStack(spacing: 4) {
            HStack(spacing: 9) {
                CopyTile(symbol: Self.symbol(info.title), done: done)
                VStack(alignment: .leading, spacing: 1) {
                    Text(info.title).themeFont(.body, size: 12, weight: .semibold).lineLimit(1)
                    Text(done ? "Copié" : info.value)
                        .themeFont(.body, size: 11)
                        .monospacedDigit()
                        .foregroundStyle(done ? ThemeStyle.themeAccent : .themeSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .dragOut(help: "Clic : copier · glisser : déposer ailleurs\n\(info.value)", payloads: { [.text(info.value)] }) {
                store.copy(info)
                flash(info.id.uuidString)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Copier \(info.title)")
            .accessibilityAction {
                store.copy(info)
                flash(info.id.uuidString)
            }
            ShelfIconButton(symbol: "pencil", label: "Modifier \(info.title)") {
                open(Form(id: info.id, title: info.title, value: info.value, group: info.group))
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: 52)
        .copySurface(done: done)
        .contextMenu {
            Button("Copier") {
                store.copy(info)
                flash(info.id.uuidString)
            }
            Button("Monter") { store.move(info, by: -1) }
            Button("Descendre") { store.move(info, by: 1) }
            Divider()
            Button("Supprimer", role: .destructive) { store.remove(info) }
        }
    }

    private var editor: some View {
        let binding = Binding(get: { form ?? Form() }, set: { form = $0 })
        let valid = !binding.wrappedValue.value.trimmingCharacters(in: .whitespaces).isEmpty
        let others = store.groups.filter { !$0.isEmpty && $0 != binding.wrappedValue.group }
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                ShelfField(placeholder: "Nom (ex. TVA)", text: binding.title)
                ShelfField(placeholder: "Groupe (facultatif)", text: binding.group)
                    .frame(maxWidth: 170)
                if !others.isEmpty {
                    Menu {
                        ForEach(others, id: \.self) { name in Button(name) { form?.group = name } }
                    } label: {
                        Image(systemName: "folder")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Choisir un groupe existant")
                }
            }
            HStack(spacing: 6) {
                ShelfField(placeholder: "Texte à copier", text: binding.value)
                    .onSubmit(commit)
                if let id = binding.wrappedValue.id, let info = store.infos.first(where: { $0.id == id }) {
                    ShelfIconButton(symbol: "trash", label: "Supprimer l'info") {
                        store.remove(info)
                        close()
                    }
                }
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

    private func commit() {
        guard let form, store.save(title: form.title, value: form.value, group: form.group, id: form.id) else { return }
        close()
    }

    private func flash(_ key: String) {
        copied = key
        Task {
            try? await Task.sleep(for: copiedDuration)
            if copied == key { copied = nil }
        }
    }

    /// A symbol for the kind of info, from its name.
    static func symbol(_ title: String) -> String {
        let name = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let kinds: [(String, String)] = [
            ("tva", "percent"), ("compte", "creditcard"), ("iban", "creditcard"), ("bic", "building.columns"),
            ("telephone", "phone"), ("mail", "envelope"), ("adresse", "mappin.and.ellipse"),
            ("entreprise", "number"), ("peppol", "number"), ("unite", "number"),
        ]
        return kinds.first { name.contains($0.0) }?.1 ?? "text.alignleft"
    }
}
