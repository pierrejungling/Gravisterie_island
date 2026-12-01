// SPDX-License-Identifier: MIT
import Foundation

/// Rewrites French quick-add phrases into the forms the parsers and the date detector read.
enum FrenchInput {
    private static let rules: [(String, String)] = [
        (#"\bpendant\s+(\d+)\s*h\s*(\d\d)\b"#, "for $1.h$2"),
        (#"\bpendant\s+(\d+)\s*(?:h|heures?)(?!\w)"#, "for $1 hours"),
        (#"\bpendant\s+(\d+)\s*(?:min|minutes?|mn)(?!\w)"#, "for $1 min"),
        (#"\b(?:tous\s+les\s+jours|chaque\s+jour|quotidien(?:nement)?)\b"#, "every day"),
        (#"\b(?:toutes\s+les\s+semaines|chaque\s+semaine|hebdomadaire)\b"#, "every week"),
        (#"\b(?:tous\s+les\s+mois|chaque\s+mois|mensuel(?:lement)?)\b"#, "every month"),
        (#"\b(?:tous\s+les\s+ans|chaque\s+année|annuel(?:lement)?)\b"#, "every year"),
        (#"\b(?:tous\s+les|chaque)\s+(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)s?\b"#, "weekly $1"),
        // "9h" and "14h30" become "9:00" and "14:30".
        (#"\b([01]?\d|2[0-3])\s?h\s?([0-5]\d)(?!\w)"#, "$1:$2"),
        (#"\b([01]?\d|2[0-3])\s?h(?!\w)"#, "$1:00"),
    ]

    static func normalize(_ text: String) -> String {
        var result = text
        // "pendant 1h30" is 90 minutes.
        let long = #"\bpendant\s+(\d+)\s*h\s*(\d\d)\b"#
        while let match = result.range(of: long, options: [.regularExpression, .caseInsensitive]) {
            let numbers = result[match].split { !$0.isNumber }.compactMap { Int($0) }
            result.replaceSubrange(match, with: "for \(numbers[0] * 60 + numbers[1]) min")
        }
        for (pattern, replacement) in rules.dropFirst() {
            result = result.replacingOccurrences(
                of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
        }
        return result
    }

    /// The date detector reads a meal's name as a time ("Déjeuner demain 13:00" becomes noon), so
    /// those words are blanked, at the same length, for detection only.
    static func maskingMeals(_ text: String) -> String {
        var result = text
        let meals = #"\b(petit[- ]déjeuner|déjeuner|dîner|souper|goûter)\b"#
        while let match = result.range(of: meals, options: [.regularExpression, .caseInsensitive]) {
            result.replaceSubrange(match, with: String(repeating: "_", count: result[match].utf16.count))
        }
        return result
    }
}
