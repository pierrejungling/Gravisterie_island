// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// The links, filed by group. A click copies one and the notch stays open for the next; each can
/// also be opened, dragged into another app, edited, or removed.
struct LinksView: View {
    let store: LinkStore
    @Binding var dropped: String?

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var form: Form?
    /// What was just copied, shown as such for a moment: a link's id or a group's name.
    @State private var copied: String?

    struct Form: Equatable {
        var id: ShelfLink.ID?
        var title = ""
        var url = ""
        var group = ""
    }

    var body: some View {
        VStack(spacing: 6) {
            if form != nil {
                editor
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
            if store.links.isEmpty, form == nil {
                VStack(spacing: 8) {
                    Image(systemName: "link").font(.system(size: 22, weight: .medium)).foregroundStyle(.themeSecondary)
                    Text("Tes liens à portée de clic").themeFont(.display, size: 14, weight: .bold)
                    Text("Site, réseaux, boutique : ajoute-les une fois, recopie-les quand tu publies.")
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
        .dropDestination(for: URL.self) { urls, _ in
            guard let address = urls.lazy.compactMap({ $0.isFileURL ? nil : LinkStore.address($0.absoluteString) }).first
            else { return false }
            open(Form(url: address))
            return true
        }
    }

    private var addButton: some View {
        chip("plus", "Ajouter un lien", prominent: true) {
            // An address on the clipboard is most likely the one to add.
            let clipboard = NSPasteboard.general.string(forType: .string).flatMap(LinkStore.address)
            let known = store.links.contains { $0.url == clipboard }
            open(Form(url: known ? "" : clipboard ?? ""))
        }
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
                    if store.links(in: name).count > 1 {
                        chip(copied == name ? "checkmark" : "doc.on.doc", copied == name ? "Copiés" : "Tout copier") {
                            store.copy(group: name)
                            flash(name)
                        }
                    }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 6)], spacing: 6) {
                ForEach(store.links(in: name)) { row($0) }
            }
        }
    }

    private func row(_ link: ShelfLink) -> some View {
        let done = copied == link.id.uuidString
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(spacing: 4) {
            Button {
                store.copy(link)
                flash(link.id.uuidString)
            } label: {
                HStack(spacing: 9) {
                    thumbnail(link, done: done)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(link.title).themeFont(.body, size: 12, weight: .semibold).lineLimit(1)
                        Text(done ? "Copié" : Self.short(link.url))
                            .themeFont(.body, size: 10)
                            .foregroundStyle(done ? ThemeStyle.themeAccent : .themeSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowGive())
            .help("Copier \(link.url)")
            .accessibilityLabel("Copier \(link.title)")
            icon("arrow.up.right", "Ouvrir \(link.title)") {
                if let url = URL(string: link.url) { NSWorkspace.shared.open(url) }
            }
            icon("pencil", "Modifier \(link.title)") {
                open(Form(id: link.id, title: link.title, url: link.url, group: link.group))
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: 52)
        .background { shape.fill(.themeInk.opacity(done ? 0.12 : 0.06)) }
        .overlay {
            if done { shape.strokeBorder(theme.color(.accent).opacity(0.7), lineWidth: 1) } else {
                shape.strokeBorder(.themeInk.opacity(0.08), lineWidth: 1)
            }
        }
        .animation(.easeOut(duration: 0.18), value: done)
        .onDrag { NSItemProvider(object: (URL(string: link.url) ?? URL(filePath: "/")) as NSURL) }
        .contextMenu {
            Button("Copier") { store.copy(link) }
            Button("Monter") { store.move(link, by: -1) }
            Button("Descendre") { store.move(link, by: 1) }
            Divider()
            Button("Supprimer", role: .destructive) { store.remove(link) }
        }
    }

    /// The site's picture, else its icon, else a symbol for the kind of site; a tick once copied.
    private func thumbnail(_ link: ShelfLink, done: Bool) -> some View {
        let preview = LinkPreviews.shared.preview(of: link.url, saved: true)
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return ZStack {
            shape.fill(.themeInk.opacity(0.07))
            if let picture = preview?.picture {
                Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
            } else if let icon = preview?.icon {
                Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit).frame(width: 22, height: 22)
            } else {
                Image(systemName: Self.symbol(link.url))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.themeAccent)
            }
            if done {
                shape.fill(theme.color(.accent).opacity(0.9))
                Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(width: 38, height: 38)
        .clipShape(shape)
        // The site's own icon on the corner of its picture, to tell two pages apart from two sites.
        .overlay(alignment: .bottomTrailing) {
            if preview?.picture != nil, let icon = preview?.icon, !done {
                Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 1)
                    .offset(x: 3, y: 3)
            }
        }
        .animation(.spring(duration: 0.25, bounce: 0.25), value: done)
    }

    private var editor: some View {
        let binding = Binding(get: { form ?? Form() }, set: { form = $0 })
        let valid = LinkStore.address(binding.wrappedValue.url) != nil
        let others = store.groups.filter { !$0.isEmpty && $0 != binding.wrappedValue.group }
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                field("Nom (ex. Site Studio)", text: binding.title)
                field("Groupe (facultatif)", text: binding.group)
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
                field("Adresse (ex. gravisterie.be)", text: binding.url)
                    .onSubmit(commit)
                if let id = binding.wrappedValue.id, let link = store.links.first(where: { $0.id == id }) {
                    icon("trash", "Supprimer le lien") {
                        store.remove(link)
                        close()
                    }
                }
                chip("xmark", "Annuler") { close() }
                chip("checkmark", "Enregistrer", prominent: valid, perform: commit)
                    .disabled(!valid)
                    .opacity(valid ? 1 : 0.5)
            }
        }
        .padding(8)
        .background { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.themeInk.opacity(0.05)) }
        .onExitCommand(perform: close)
    }

    private func commit() {
        guard let form, store.save(title: form.title, url: form.url, group: form.group, id: form.id) else { return }
        close()
    }

    private func field(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text, prompt: theme.prompt(placeholder, .callout))
            .textFieldStyle(.plain)
            .themeFont(.body, size: 12)
            .takesKeyboard(true)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.themeInk.opacity(0.08)) }
    }

    private func chip(_ symbol: String, _ title: String, prominent: Bool = false, perform: @escaping () -> Void)
        -> some View
    {
        Button(action: perform) {
            HStack(spacing: 4) {
                MorphingSymbol(name: symbol).font(.system(size: 9.5, weight: .bold))
                Text(title).themeFont(.body, size: 11, weight: .semibold).fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .foregroundStyle(prominent ? ThemeStyle.themeOnAccent : .themeInk)
            .background { Capsule().fill(prominent ? ThemeStyle.themeAccent : .themeInk.opacity(0.1)) }
            .contentShape(Capsule())
        }
        .buttonStyle(PlayerPressStyle(diameter: 0))
    }

    private func icon(_ symbol: String, _ label: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).frame(width: 26, height: 28)
        }
        .buttonStyle(PlayerPressStyle(diameter: 26))
        .help(label)
        .accessibilityLabel(label)
    }

    private func flash(_ key: String) {
        copied = key
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if copied == key { copied = nil }
        }
    }

    /// A symbol for the kind of site.
    static func symbol(_ address: String) -> String {
        let host = URL(string: address)?.host()?.lowercased() ?? ""
        let sites: [(String, String)] = [
            ("instagram.", "camera"), ("facebook.", "person.2"), ("tiktok.", "music.note"),
            ("youtube.", "play.rectangle"), ("youtu.be", "play.rectangle"), ("linkedin.", "briefcase"),
            ("pinterest.", "pin"), ("wa.me", "message"), ("whatsapp.", "message"), ("etsy.", "bag"),
        ]
        return sites.first { host.contains($0.0) }?.1 ?? "globe"
    }

    /// The address without its scheme and "www.".
    static func short(_ address: String) -> String {
        var text = address
        for prefix in ["https://", "http://", "www."] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }
}

private struct RowGive: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.13), value: configuration.isPressed)
    }
}
