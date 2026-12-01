// SPDX-License-Identifier: MIT
import Foundation

/// A note of Apple's Notes as plain text, only when nothing would be lost.
///
/// Notes hands scripts a note's body as HTML, which says less than the note holds: a checklist looks
/// like any list, and writing a body back replaces the whole note. So a note is editable here only
/// when its text, turned back into HTML, is its own HTML again. Anything more (lists, pictures,
/// tables, links, bold) is read-only in the island and edited in Notes.
struct AppleNoteText: Equatable {
    var text: String
    /// The tags around the first line, such as a title's heading, put back as they were.
    var titleOpening = ""
    var titleClosing = ""

    /// Nil when the note holds more than this can keep.
    init?(html: String) {
        let compact = Self.compact(html)
        guard !compact.isEmpty else {
            text = ""
            return
        }
        guard compact.hasPrefix("<div>"), compact.hasSuffix("</div>") else { return nil }
        var lines = String(compact.dropFirst(5).dropLast(6)).components(separatedBy: "</div><div>")
        // The title may be a heading, bold, or sized; only the first line may be.
        if let match = lines[0].wholeMatch(
            of: /((?:<(?:b|h1|h2|h3|span(?: style="font-size: ?\d+px;?")?)>)+)([^<]+)((?:<\/(?:b|h1|h2|h3|span)>)+)/)
        {
            titleOpening = String(match.1)
            titleClosing = String(match.3)
            lines[0] = String(match.2)
        }
        var plain: [String] = []
        for line in lines {
            if line == "<br>" {
                plain.append("")
            } else if line.contains("<") {
                return nil
            } else {
                plain.append(Self.unescape(line))
            }
        }
        text = plain.joined(separator: "\n")
        guard Self.same(self.html(for: text), compact) else { return nil }
    }

    /// The note's HTML holding `text`.
    func html(for text: String) -> String {
        text.components(separatedBy: "\n").enumerated().map { index, line in
            if line.isEmpty { return "<div><br></div>" }
            let escaped = Self.escape(line)
            return index == 0 ? "<div>\(titleOpening)\(escaped)\(titleClosing)</div>" : "<div>\(escaped)</div>"
        }
        .joined(separator: "\n")
    }

    /// A new note, in plain lines.
    static func html(forNew text: String) -> String { AppleNoteText(plain: text).html(for: text) }

    private init(plain: String) { text = plain }

    /// Without the line breaks Notes puts between blocks.
    static func compact(_ html: String) -> String {
        html.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: ">\n<", with: "><")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Alike but for the ways of writing the same character.
    private static func same(_ rebuilt: String, _ original: String) -> Bool {
        func canonical(_ html: String) -> String { escape(unescape(compact(html)), tags: false) }
        return canonical(rebuilt) == canonical(original)
    }

    static func escape(_ text: String, tags: Bool = true) -> String {
        var result = text
        if tags {
            result = result.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            // Runs of spaces would collapse in HTML.
            result = result.replacingOccurrences(of: "  ", with: " \u{a0}").replacingOccurrences(of: "\t", with: " \u{a0}")
        }
        return result
    }

    static func unescape(_ text: String) -> String {
        var result = text
        for (entity, character) in [
            ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", "\u{a0}"),
            ("&amp;", "&"),
        ] {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        return result
    }
}
