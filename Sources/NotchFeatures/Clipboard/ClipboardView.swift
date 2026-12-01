// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// The clipboard tab: search, then click a card (or press Return for the first match) to put it
/// back on the clipboard. What you copied fills the tab as a bento of cards, newest first, each as
/// tall as what it holds (a wide image or long text spans two columns), colored if you gave it a
/// color. Favorites come first and stay. Select mode ticks cards to delete together, and Clear
/// deletes all but favorites.
struct ClipboardView: View {
    let clipboard: ClipboardFeature
    @Environment(\.theme) private var theme
    @State private var query = ""
    @FocusState private var searching: Bool
    /// Clicking a row ticks it instead of copying it.
    @State private var selecting = false
    @State private var selected: Set<ClipItem.ID> = []
    /// Clear asks once more, until the pointer leaves it.
    @State private var confirmingClear = false
    /// How many cards the grid lays out; Show more adds a page.
    // ponytail: the bento grid isn't lazy, so it lays out a page at a time rather than all 200.
    @State private var shown = Self.page
    @State private var filter = ClipFilter.all
    /// What was just copied, shown as such for a moment: a card's id, or one file's path.
    @State private var copied: String?
    /// File groups whose list is unfolded.
    @State private var unfolded: Set<ClipItem.ID> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let page = 60

    var body: some View {
        if !clipboard.isRecording {
            FeatureUnavailableView(
                symbol: "doc.on.clipboard", title: "Keep what you copy",
                message: "Textes, liens, images et fichiers copiés, gardés sur ce Mac pour les retrouver. "
                    + "Les mots de passe et contenus privés sont ignorés.",
                action: (label: "Activer", perform: clipboard.startRecording))
        } else if clipboard.access == .asks || clipboard.access == .denied {
            FeatureUnavailableView(
                symbol: "lock", title: "Let Gravisterie Island read what you copy",
                message: "Dans Réglages Système › Confidentialité et sécurité › Coller depuis d'autres apps, règle Gravisterie Island sur "
                    + "Toujours autoriser. Sinon macOS demande à chaque fois.",
                action: (
                    label: "Ouvrir la confidentialité",
                    perform: { NSWorkspace.shared.open(.privacySettings("Privacy_Pasteboard")) }
                )
            )
            .onAppear(perform: clipboard.refreshAccess)
        } else {
            history
                .onAppear {
                    clipboard.refreshAccess()
                    takeSearch()
                }
                .onChange(of: clipboard.wantsSearch) { takeSearch() }
        }
    }

    private var history: some View {
        let found = clipboard.search(query).filter(filter.includes)
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                ThemeSymbol("magnifyingglass").themeFont(.body, .caption).opacity(0.6)
                TextField(
                    "Chercher dans tes copies", text: $query, prompt: theme.prompt("Chercher dans tes copies")
                )
                .textFieldStyle(.plain)
                .themeFont(.body, .body)
                .focused($searching)
                .onSubmit { if let first = found.first { copy(first) } }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .themePlatter(0.1, in: RoundedRectangle(cornerRadius: 8))
            filterRow
            if found.isEmpty {
                FeatureUnavailableView(
                    symbol: "doc.on.clipboard", title: clipboard.items.isEmpty ? "Rien de copié" : "Aucun résultat",
                    message: clipboard.items.isEmpty ? "Copie quelque chose, il apparaîtra ici." : "Essaie d'autres mots.")
            } else {
                ScrollView(.vertical) {
                    BentoLayout(spacing: 8, minimumColumn: 200) {  // room for a card's buttons
                        ForEach(Array(found.prefix(shown).enumerated()), id: \.element.id) { index, item in
                            card(item, number: index < 9 && !selecting ? index + 1 : nil)
                                .layoutValue(key: BentoSpan.self, value: span(item))
                        }
                    }
                    .padding(2)
                    if found.count > shown {
                        footerButton("Afficher \(min(found.count - shown, Self.page)) de plus") { shown += Self.page }
                            .padding(.vertical, 4)
                    }
                }
                .scrollIndicators(.never)
                .fadingEdges(.vertical, length: 8)
            }
            if !clipboard.items.isEmpty { footer(found) }
        }
        .background { numberKeys(found) }
    }

    /// The kinds to narrow the history to.
    private var filterRow: some View {
        HStack(spacing: 4) {
            ForEach(ClipFilter.allCases) { kind in
                let chosen = filter == kind
                Button {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.24, bounce: 0.1)) { filter = kind }
                    shown = Self.page
                } label: {
                    Text(kind.title)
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
            Spacer(minLength: 0)
        }
    }

    /// While the tab has the keyboard: ⌘1 to ⌘9 copy the first cards, and ⌥⌘ pastes them.
    private func numberKeys(_ found: [ClipItem]) -> some View {
        ZStack {
            ForEach(Array(found.prefix(9).enumerated()), id: \.element.id) { index, item in
                let key = KeyEquivalent(Character("\(index + 1)"))
                Button("") { copy(item) }.keyboardShortcut(key, modifiers: .command)
                Button("") { clipboard.paste(item) }.keyboardShortcut(key, modifiers: [.command, .option])
            }
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// How many are ticked or kept, and at the bottom right, Select and Clear, or while selecting,
    /// Select All, Delete, and Done.
    private func footer(_ found: [ClipItem]) -> some View {
        let keptByClear = clipboard.items.count { !$0.favorite }
        let allTicked = !found.isEmpty && found.allSatisfy { selected.contains($0.id) }
        return HStack(spacing: 8) {
            Group {
                if selecting {
                    Text("\(selected.count) sélectionnés")
                } else {
                    Text("\(clipboard.items.count) élément(s)")
                }
            }
            .themeFont(.body, .caption2)
            .monospacedDigit()
            .foregroundStyle(.themeInk.opacity(0.5))
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                if selecting {
                    footerButton(allTicked ? "Tout désélectionner" : "Tout sélectionner") {
                        selected = allTicked ? [] : Set(found.map(\.id))
                    }
                    footerButton("Supprimer", tint: .red) {
                        clipboard.remove(selected)
                        selected = []
                        if clipboard.items.isEmpty { selecting = false }
                    }
                    .disabled(selected.isEmpty)
                    .opacity(selected.isEmpty ? 0.4 : 1)
                    .help("Supprimer la sélection, favoris compris")
                    footerButton("Terminé") {
                        selecting = false
                        selected = []
                    }
                } else {
                    footerButton("Sélectionner") {
                        confirmingClear = false
                        selecting = true
                    }
                    .help("Sélectionne des éléments à supprimer")
                    footerButton(
                        confirmingClear ? "Effacer \(keptByClear) élément(s) ?" : "Effacer",
                        tint: confirmingClear ? .red : nil
                    ) {
                        if confirmingClear {
                            clipboard.clear()
                            confirmingClear = false
                        } else {
                            confirmingClear = true
                        }
                    }
                    .disabled(keptByClear == 0)
                    .opacity(keptByClear == 0 ? 0.4 : 1)
                    .onHover { if !$0 { confirmingClear = false } }
                    .help(keptByClear == 0 ? "Il ne reste que les favoris" : "Tout supprimer sauf les favoris")
                }
            }
            .background(GlassPlatter(shape: Capsule()))
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)  // clear of the resize grip in the notch's corner
    }

    /// `tint` is the theme's ink unless given, like Clear's red while it asks to confirm.
    private func footerButton(_ title: LocalizedStringKey, tint: Color? = nil, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Text(title)
                .themeFont(.body, .caption, weight: .semibold)
                .padding(.horizontal, 10)
                .frame(height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint ?? theme.color(.ink))
    }

    /// The search field takes the keyboard when the tab opened from its shortcut.
    private func takeSearch() {
        guard clipboard.wantsSearch else { return }
        clipboard.wantsSearch = false
        searching = true
    }

    /// A thumbnail's longest side in pixels: a two-column card's width at 2×.
    private static let thumbnailSize = 600

    /// Two columns for a wide image or long text, one otherwise.
    private func span(_ item: ClipItem) -> Int {
        switch item.kind {
        case .image:
            guard let size = clipboard.thumbnail(for: item, size: Self.thumbnailSize)?.size, size.height > 0
            else { return 1 }
            return size.width / size.height >= 1.6 ? 2 : 1
        case .text: return item.text.count > 140 ? 2 : 1
        case .link: return 1
        case .files: return unfolded.contains(item.id) ? 2 : 1
        }
    }

    /// One thing copied as a card: its kind and favorite star at the top, then what it holds (an
    /// image at the card's width, text wrapping down), and where it came from. A card is as tall as
    /// what it holds, up to a limit; a color given to a card fills it.
    private func card(_ item: ClipItem, number: Int?) -> some View {
        let ticked = selected.contains(item.id)
        let radius =
            theme.surface.pattern?.kind == .topo ? 10 : theme.controls?.radius.map { CGFloat($0) } ?? 12
        let tint = item.color.flatMap(ClipColor.init(rawValue:))?.color(dark: theme.appearance == .dark)
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                cardHeader(item, ticked: ticked, number: number)
                grab(content(item).frame(maxWidth: .infinity, alignment: .topLeading), item, ticked: ticked)
            }
            if !selecting {
                actions(item)
                if unfolded.contains(item.id), item.paths.count > 1 { fileList(item) }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .copySurface(done: done(item), radius: radius, tint: tint, ticked: ticked)
        .contextMenu {
            Button("Copier") { copy(item) }
            Button(item.favorite ? "Retirer des favoris" : "Ajouter aux favoris") { clipboard.toggleFavorite(item) }
            Picker(
                "Couleur",
                selection: Binding(get: { item.color }, set: { clipboard.setColor($0, for: item) })
            ) {
                Text("Par défaut").tag(Int?.none)
                ForEach(ClipColor.allCases, id: \.self) { color in
                    Label {
                        Text(color.name)
                    } icon: {
                        Image(nsImage: color.swatch(dark: theme.appearance == .dark))
                    }
                    .tag(Int?.some(color.rawValue))
                }
            }
            Divider()
            Button("Supprimer") { delete(item) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(ticked ? .isSelected : [])
        .accessibilityAction(named: "Supprimer") { delete(item) }
    }

    /// A click on a part of a card copies it (⌥-click pastes into the app in front), or ticks it
    /// while selecting; a drag takes what it holds into another app.
    private func grab(_ part: some View, _ item: ClipItem, ticked: Bool) -> some View {
        part
            .contentShape(Rectangle())
            .dragOut(
                help: selecting ? (ticked ? "Désélectionner" : "Sélectionner") : tooltip(item),
                payloads: { selecting ? [] : dragged(item) }
            ) {
                if !selecting {
                    NSEvent.modifierFlags.contains(.option) ? clipboard.paste(item) : copy(item)
                } else if ticked {
                    selected.remove(item.id)
                } else {
                    selected.insert(item.id)
                }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { copy(item) }
    }

    /// What can be done with a card, by what it holds.
    private func actions(_ item: ClipItem) -> some View {
        HStack(spacing: 5) {
            switch item.kind {
            case .link:
                copyButton(item, "doc.on.doc", "Copier")
                action("safari", "Ouvrir", prominent: true) { clipboard.open(item) }
            case .files:
                if item.imageFilePath != nil {
                    copyButton(item, "photo", "Image", as: .image, prominent: clipboard.imageFileChoice == .image)
                        .help("Recopier l'image elle-même")
                    copyButton(item, "doc", "Fichier", as: .file, prominent: clipboard.imageFileChoice == .file)
                        .help("Recopier le fichier")
                } else {
                    copyButton(item, "doc.on.doc", item.paths.count > 1 ? "Tout copier" : "Copier", as: .file)
                }
                action("folder", nil) { clipboard.reveal(item.existingFiles) }
                    .help(item.existingFiles.isEmpty ? "Introuvable : déplacé ou supprimé" : "Afficher dans le Finder")
                    .disabled(item.existingFiles.isEmpty)
                if item.paths.count > 1 {
                    action(unfolded.contains(item.id) ? "chevron.up" : "list.bullet", nil) {
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.1)) {
                            unfolded.formSymmetricDifference([item.id])
                        }
                    }
                    .help(unfolded.contains(item.id) ? "Replier la liste" : "Voir les fichiers un par un")
                }
            case .image, .text:
                copyButton(item, "doc.on.doc", "Copier")
            }
            Spacer(minLength: 0)
            action("arrow.down.doc", nil) { clipboard.paste(item) }
                .help("Coller directement dans l'app au premier plan (⌥-clic). Demande l'accès Accessibilité.")
        }
    }

    private func action(
        _ symbol: String, _ title: String?, prominent: Bool = false, perform: @escaping () -> Void
    ) -> some View {
        Button(action: perform) {
            HStack(spacing: 4) {
                MorphingSymbol(name: symbol).font(.system(size: 10, weight: .semibold))
                if let title {
                    Text(title).themeFont(.body, size: 10.5, weight: .semibold).lineLimit(1).fixedSize()
                }
            }
            .padding(.horizontal, title == nil ? 0 : 8)
            .frame(minWidth: 24, minHeight: 22)
            .foregroundStyle(prominent ? ThemeStyle.themeOnAccent : .themeInk)
            .background {
                Capsule().fill(prominent ? ThemeStyle.themeAccent : .themeInk.opacity(0.1))
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PlayerPressStyle(diameter: 0))
        .accessibilityLabel(title ?? symbol)
    }

    /// Copies without closing the notch, and says so on the card, as the shelf's links do.
    private func copy(_ item: ClipItem, as form: PickForm = .automatic) {
        clipboard.pick(item, as: form, keepingPlace: true)
        flash("\(item.id)")
    }

    private func flash(_ key: String) {
        copied = key
        Task {
            try? await Task.sleep(for: copiedDuration)
            if copied == key { copied = nil }
        }
    }

    private func done(_ item: ClipItem) -> Bool { copied == "\(item.id)" }

    private func copyButton(
        _ item: ClipItem, _ symbol: String, _ title: String, as form: PickForm = .automatic, prominent: Bool = false
    ) -> some View {
        action(symbol, title, prominent: prominent) { copy(item, as: form) }
    }

    /// The group's files, each to copy or show on its own.
    private func fileList(_ item: ClipItem) -> some View {
        VStack(spacing: 2) {
            ForEach(item.paths, id: \.self) { path in
                let here = FileManager.default.fileExists(atPath: path)
                HStack(spacing: 7) {
                    HStack(spacing: 7) {
                        FilePreview(path: path, side: 18)
                        Text(URL(filePath: path).lastPathComponent)
                            .themeFont(.body, size: 11)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                    .dragOut(help: path, payloads: { here ? [.file(URL(filePath: path))] : [] }) {
                        guard here else { return }
                        clipboard.pickFile(path)
                        flash(path)
                    }
                    if here {
                        action(copied == path ? "checkmark" : "doc.on.doc", nil) {
                            clipboard.pickFile(path)
                            flash(path)
                        }
                        .help("Copier ce fichier seul")
                        action("folder", nil) { clipboard.reveal([URL(filePath: path)]) }.help("Afficher dans le Finder")
                    } else {
                        Text("Introuvable").themeFont(.body, size: 10).foregroundStyle(.themeSecondary)
                    }
                }
                .padding(.vertical, 1)
            }
        }
        .transition(.opacity)
    }

    /// The whole text under the pointer, cut at a few hundred characters, and how to paste.
    private func tooltip(_ item: ClipItem) -> String {
        let text = item.kind == .image ? "Recopier l'image" : String(item.text.prefix(700))
        return text + "\n\nClic : recopier · ⌥-clic : coller"
    }

    /// What a card carries out of the notch: every file of a group at once.
    private func dragged(_ item: ClipItem) -> [DragPayload] {
        switch item.kind {
        case .text: [.text(item.text)]
        case .link: [item.webAddress == nil ? .text(item.text) : .link(item.text)]
        case .files: item.existingFiles.map { DragPayload.file($0) }
        case .image: clipboard.dragFile(for: item).map { [.file($0)] } ?? []
        }
    }

    /// The card's tile, kind and age, laid out like a link on the shelf, and its star, or while
    /// selecting, its tick.
    private func cardHeader(_ item: ClipItem, ticked: Bool, number: Int?) -> some View {
        let copied = done(item)
        let label = HStack(spacing: 9) {
            CopyTile(
                icon: item.kind == .link ? LinkPreviews.shared.preview(of: item.text)?.icon : nil,
                symbol: symbol(item), done: copied)
            VStack(alignment: .leading, spacing: 1) {
                Text(title(item)).themeFont(.body, size: 12, weight: .semibold).lineLimit(1)
                Text(copied ? "Copié" : detail(item))
                    .themeFont(.body, size: 10)
                    .foregroundStyle(copied ? ThemeStyle.themeAccent : .themeSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        return HStack(spacing: 9) {
            grab(label, item, ticked: ticked)
            if let number {
                Text("⌘\(number)").themeFont(.mono, size: 9.5).foregroundStyle(.themeInk.opacity(0.4))
            }
            if selecting {
                ThemeSymbol(ticked ? "checkmark.circle.fill" : "circle")
                    .themeFont(.body, size: 13)
                    .foregroundStyle(ticked ? theme.color(.accent) : theme.color(.ink).opacity(0.4))
            } else {
                Button {
                    clipboard.toggleFavorite(item)
                } label: {
                    ThemeSymbol(item.favorite ? "star.fill" : "star")
                        .themeFont(.body, .caption)
                        .foregroundStyle(item.favorite ? .yellow : theme.color(.ink).opacity(0.4))  // a gold star
                }
                .buttonStyle(.plain)
                .help(item.favorite ? "Retirer des favoris" : "Garder en favori")
                .accessibilityLabel(item.favorite ? "Favori" : "Pas en favori")
            }
        }
    }

    private func delete(_ item: ClipItem) {
        clipboard.remove(item)
        selected.remove(item.id)
    }

    /// What a card holds: an image at the card's width (up to 180 pt tall); a color's swatch; a
    /// link's site over its address; files' icon and names; text wrapping down, up to eight lines.
    @ViewBuilder private func content(_ item: ClipItem) -> some View {
        switch item.kind {
        case .image:
            if let image = clipboard.thumbnail(for: item, size: Self.thumbnailSize) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                ThemeSymbol("photo").themeFont(.body, size: 22).opacity(0.5)
            }
        case .files:
            VStack(alignment: .leading, spacing: 6) {
                if item.paths.count > 1 {
                    ClipFolder(paths: item.paths)
                } else if let path = item.imageFilePath, let picture = FilePreview.thumbnail(path) {
                    // A copied image file shows its picture first.
                    Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    FilePreview(path: item.paths.first ?? "/", side: 34)
                }
                Text(item.paths.prefix(3).map { URL(filePath: $0).lastPathComponent }.joined(separator: item.paths.count > 1 ? ", " : "\n"))
                    .themeFont(.body, item.paths.count > 1 ? .caption : .callout)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
        case .link:
            let preview = LinkPreviews.shared.preview(of: item.text)
            VStack(alignment: .leading, spacing: 4) {
                if let picture = preview?.picture {
                    LinkPicture(picture: picture, height: 96)
                }
                Text(item.text)
                    .themeFont(.body, .caption2)
                    .foregroundStyle(.themeInk.opacity(0.6))
                    .lineLimit(2)
            }
        case .text:
            if let swatch = Self.hexColor(item.text) {
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(swatch).frame(height: 44)
                    Text(item.text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
                        .themeFont(.mono, .callout)
                }
            } else {
                Text(item.text).themeFont(.body, .callout).lineLimit(8)
            }
        }
    }

    /// A copied color such as "#FF8A4C", to show as its swatch.
    static func hexColor(_ text: String) -> Color? {
        let hex = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hex.wholeMatch(of: /#?[0-9A-Fa-f]{6}/) != nil, let value = Int(hex.trimmingPrefix("#"), radix: 16)
        else { return nil }
        return Color(
            red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }

    private func kind(_ item: ClipItem) -> String {
        switch item.kind {
        case .image: "Image"
        case .files: item.paths.count == 1 ? "Fichier" : "\(item.paths.count) fichiers"
        case .link: "Lien"
        case .text: Self.hexColor(item.text) == nil ? "Texte" : "Couleur"
        }
    }

    /// A link goes by its site; anything else by its kind.
    private func title(_ item: ClipItem) -> String {
        guard item.kind == .link, let host = URL(string: item.text)?.host() else { return kind(item) }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private func symbol(_ item: ClipItem) -> String {
        switch item.kind {
        case .image: "photo"
        case .files: "folder.fill"
        case .link: "link"
        case .text: "text.alignleft"
        }
    }

    private func detail(_ item: ClipItem) -> String {
        let when = item.copied.formatted(.relative(presentation: .named))
        return [item.source, when].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A site's preview picture, cropped to a band.
struct LinkPicture: View {
    let picture: NSImage
    let height: CGFloat

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay { Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill) }
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .transition(.opacity)
            .accessibilityHidden(true)
    }
}

/// The colors a clipboard card can take, like sticky notes: a soft tint on a light sheet, a deep
/// tone on a dark one, so the theme's ink reads on both.
enum ClipColor: Int, CaseIterable {
    case coral, peach, sand, mint, sage, fog, storm, dusk, blossom, clay

    var name: String { "\(self)".capitalized }

    func color(dark: Bool) -> Color {
        let hex = dark ? Self.deep[rawValue] : Self.soft[rawValue]
        return Color(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }

    /// A dot of the color for the card's menu, drawn as it is rather than as a template.
    func swatch(dark: Bool) -> NSImage {
        let color = NSColor(color(dark: dark))
        return NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
    }

    private static let soft = [
        0xF8B4AC, 0xF5AB82, 0xF9F0B0, 0xDCF2CE, 0xB8DCD2, 0xD6E5EE, 0xB2CDDE, 0xD6C3DE, 0xF3DFDA, 0xE7E0D2,
    ]
    private static let deep = [
        0x7A2433, 0x6E3321, 0x7A5314, 0x2D5242, 0x175F5A, 0x2B5E73, 0x2E4559, 0x4B3561, 0x6B3C51, 0x4E473E,
    ]
}

/// How many columns a card spans in a `BentoLayout`.
struct BentoSpan: LayoutValueKey {
    static let defaultValue = 1
}

/// Cards in as many columns as fit, each as tall as it asks to be at its width, placed in turn where
/// the columns it spans end highest, so they pack like a bento box.
struct BentoLayout: Layout {
    var spacing: CGFloat
    var minimumColumn: CGFloat = 140

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimumColumn * 3
        let frames = Self.frames(width: width, spacing: spacing, minimumColumn: minimumColumn, subviews: subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = Self.frames(
            width: bounds.width, spacing: spacing, minimumColumn: minimumColumn, subviews: subviews)
        for (subview, frame) in zip(subviews, frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size))
        }
    }

    private static func frames(width: CGFloat, spacing: CGFloat, minimumColumn: CGFloat, subviews: Subviews)
        -> [CGRect]
    {
        frames(width: width, spacing: spacing, minimumColumn: minimumColumn, spans: subviews.map { $0[BentoSpan.self] })
        {
            index, cardWidth in subviews[index].sizeThatFits(ProposedViewSize(width: cardWidth, height: nil)).height
        }
    }

    /// Where each card goes: `height` says how tall card `index` is at a width. A card spanning more
    /// columns than fit takes them all.
    static func frames(
        width: CGFloat, spacing: CGFloat, minimumColumn: CGFloat, spans: [Int],
        height: (_ index: Int, _ width: CGFloat) -> CGFloat
    ) -> [CGRect] {
        let columns = max(1, Int((width + spacing) / (minimumColumn + spacing)))
        let column = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        var bottoms = [CGFloat](repeating: 0, count: columns)
        return spans.enumerated().map { index, span in
            let span = min(max(span, 1), columns)
            let start =
                (0...(columns - span)).min { a, b in
                    bottoms[a..<a + span].max()! < bottoms[b..<b + span].max()!
                } ?? 0
            let top = bottoms[start..<start + span].max() ?? 0
            let cardWidth = column * CGFloat(span) + spacing * CGFloat(span - 1)
            let frame = CGRect(
                x: CGFloat(start) * (column + spacing), y: top, width: cardWidth, height: height(index, cardWidth))
            for filled in start..<start + span { bottoms[filled] = frame.maxY + spacing }
            return frame
        }
    }
}
