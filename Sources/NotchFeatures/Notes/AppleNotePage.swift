// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import WebKit

/// A note's own HTML as a page: its headings, styles, lists, tables, pictures and links. The page
/// runs no script and fetches nothing: only what the note itself holds is shown.
enum AppleNotePage {
    static func document(_ body: String, ink: String, accent: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
        <style>
        body { margin: 10px 12px; font: 12.5px/1.45 -apple-system, sans-serif; color: \(ink); background: transparent; overflow-wrap: anywhere; }
        div { min-height: 1.2em; } h1 { font-size: 18px; margin: 0 0 4px; } h2 { font-size: 15px; margin: 8px 0 3px; }
        h3 { font-size: 13px; margin: 6px 0 2px; } ul, ol { margin: 3px 0; padding-left: 20px; } li { margin: 2px 0; }
        img { max-width: 100%; height: auto; border-radius: 6px; margin: 4px 0; } a { color: \(accent); }
        table { border-collapse: collapse; margin: 4px 0; } td { border: 1px solid rgba(128,128,128,.45); padding: 3px 7px; }
        font[face] { font-family: ui-monospace, monospace; }
        </style></head><body>\(linked(body))</body></html>
        """
    }

    /// Web addresses typed as plain text become links, outside the tags and links already there.
    static func linked(_ html: String) -> String {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return html
        }
        var result = ""
        var inLink = false
        var rest = Substring(html)
        while !rest.isEmpty {
            if rest.first == "<" {
                let end = rest.firstIndex(of: ">").map { rest.index(after: $0) } ?? rest.endIndex
                let tag = rest[..<end]
                if tag.lowercased().hasPrefix("<a ") { inLink = true }
                if tag.lowercased().hasPrefix("</a") { inLink = false }
                result += tag
                rest = rest[end...]
                continue
            }
            let end = rest.firstIndex(of: "<") ?? rest.endIndex
            var text = String(rest[..<end])
            if !inLink {
                let found = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
                for match in found.reversed() {
                    guard let range = Range(match.range, in: text), let url = match.url,
                        opens(url)
                    else { continue }
                    let address = url.absoluteString.replacingOccurrences(of: "\"", with: "%22")
                    text.replaceSubrange(range, with: "<a href=\"\(address)\">\(text[range])</a>")
                }
            }
            result += text
            rest = rest[end...]
        }
        return result
    }

    /// The links a click may hand to the Mac.
    static func opens(_ url: URL) -> Bool { ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") }
}

struct AppleNoteWebView: NSViewRepresentable {
    let document: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")  // the panel shows through
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard context.coordinator.shown != document else { return }
        context.coordinator.shown = document
        view.loadHTMLString(document, baseURL: nil)
    }

    /// The page never goes anywhere: a clicked link opens outside, and nothing else loads.
    final class Coordinator: NSObject, WKNavigationDelegate {
        var shown = ""

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            if action.navigationType == .linkActivated {
                if let url = action.request.url, AppleNotePage.opens(url) { NSWorkspace.shared.open(url) }
                return decisionHandler(.cancel)
            }
            decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }
}
