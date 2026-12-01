// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import UniformTypeIdentifiers

/// What a copied image file goes back as when its card is clicked.
public enum ImageFileChoice: String, CaseIterable, Sendable {
    case file, image
}

/// How an item goes back on the clipboard.
enum PickForm: Equatable {
    /// As it was copied; a lone image file follows the user's choice.
    case automatic
    /// The picture itself, to paste into a document or a message.
    case image
    /// The files, to paste into the Finder.
    case file
}

extension ClipItem {
    /// The path, when the item is a single image file: it can go back as the picture or as the file.
    var imageFilePath: String? {
        guard paths.count == 1, let path = paths.first,
            UTType(filenameExtension: URL(filePath: path).pathExtension)?.conforms(to: .image) == true
        else { return nil }
        return path
    }

    /// The address to open, for a link: web addresses only.
    var webAddress: URL? {
        guard kind == .link, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        else { return nil }
        return url
    }

    /// The files that are still where they were copied from.
    var existingFiles: [URL] {
        paths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(filePath: $0) }
    }
}

/// The history's filter chips.
enum ClipFilter: String, CaseIterable, Identifiable {
    case all, images, links, files, text

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "Tout"
        case .images: "Images"
        case .links: "Liens"
        case .files: "Fichiers"
        case .text: "Texte"
        }
    }

    /// An image file counts as an image and as a file.
    func includes(_ item: ClipItem) -> Bool {
        switch self {
        case .all: true
        case .images: item.kind == .image || item.imageFilePath != nil
        case .links: item.kind == .link
        case .files: item.kind == .files
        case .text: item.kind == .text
        }
    }
}

extension ClipboardFeature {
    /// Opens a copied link in the browser.
    func open(_ item: ClipItem) {
        guard let url = item.webAddress else { return }
        NSWorkspace.shared.open(url)
        onPicked?()
    }

    /// Shows copied files where they are, selected in the Finder.
    func reveal(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
        onPicked?()
    }

    /// Puts the item back on the clipboard and types ⌘V into the app in front, as Maccy can. macOS
    /// only lets an app with Accessibility access do that: without it, the item is just copied, and
    /// macOS is asked to show where to allow it.
    func paste(_ item: ClipItem, as form: PickForm = .automatic) {
        let trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        pick(item, as: form)
        guard trusted else { return }
        onPicked?()  // pasting needs the keyboard back in the app in front
        Task {
            // Time for the notch to close and give the keyboard back.
            try? await Task.sleep(for: .milliseconds(220))
            let source = CGEventSource(stateID: .combinedSessionState)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: down)  // V
                event?.flags = .maskCommand
                event?.post(tap: .cghidEventTap)
            }
        }
    }
}
