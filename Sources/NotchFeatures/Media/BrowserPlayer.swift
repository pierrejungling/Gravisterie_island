// SPDX-License-Identifier: MIT
import Foundation
import NotchCore

/// A video or a song in a browser tab that macOS won't send commands to, worked by running a few
/// lines of JavaScript in that tab through AppleScript. The browser refuses until its user allows
/// "JavaScript from Apple Events" in its developer settings.
///
/// Nothing from a web page is ever written into a script: tabs are listed first, their titles are
/// compared here, and the chosen one is addressed by its window and tab numbers.
public enum BrowserPlayer: String, Sendable {
    case safari = "com.apple.Safari"
    case chrome = "com.google.Chrome"

    public var name: String { self == .safari ? "Safari" : "Chrome" }

    /// Where its user allows it.
    var howToAllow: String {
        switch self {
        case .safari:
            "Safari › Réglages › Avancées : afficher les fonctions pour développeurs, puis Développement › "
                + "autoriser JavaScript à partir des événements Apple."
        case .chrome: "Chrome › Présentation › Développeur › Autoriser JavaScript à partir d'Apple Events."
        }
    }

    public enum Action: Equatable, Sendable {
        case playPause, forward, back, seek(Double)
    }

    public enum Outcome: Equatable, Sendable {
        case done
        /// The browser doesn't allow JavaScript from Apple events.
        case scriptsOff
        /// macOS doesn't let the app automate the browser.
        case denied
        /// No tab with this title has anything playing or paused.
        case notFound
        case failed
    }

    /// The media that has played in this page, the playing one first, then the longest.
    private static let pick =
        "var m=Array.from(document.querySelectorAll('video,audio')).filter(function(e){return !e.paused||e.currentTime>0});"
        + "m.sort(function(a,b){return (a.paused-b.paused)||((b.duration||0)-(a.duration||0))});"

    /// The page's media title, or nothing without media.
    static let probe =
        "(function(){" + pick + "if(!m.length)return '';var d=navigator.mediaSession&&navigator.mediaSession.metadata;"
        + "return (d&&d.title)||document.title})()"

    static func script(for action: Action) -> String {
        let body =
            switch action {
            case .playPause: "if(e.paused){e.play()}else{e.pause()}"
            case .forward: "e.currentTime+=15"
            case .back: "e.currentTime-=15"
            // A number formatted here: nothing else can get into the script.
            case .seek(let seconds): "e.currentTime=\(String(format: "%.2f", seconds.isFinite ? max(0, seconds) : 0))"
            }
        return "(function(){" + pick + "if(!m.length)return '';var e=m[0];" + body + ";return 'ok'})()"
    }

    private func evaluate(_ javaScript: String) -> String {
        self == .safari
            ? "do JavaScript \"\(javaScript)\" in tab t of window w"
            : "execute tab t of window w javascript \"\(javaScript)\""
    }

    /// One line per tab that has media: window, tab, title, separated by tabulations.
    var listScript: String {
        // Inside a browser's `tell`, the word `tab` means one of its tabs, not the tab character, so
        // the separator is spelled as a character code.
        """
        set sep to (character id 9)
        with timeout of 4 seconds
        tell application id "\(rawValue)"
            set found to ""
            set refusal to ""
            repeat with w from 1 to count of windows
                set n to 0
                try
                    set n to count of tabs of window w
                end try
                repeat with t from 1 to n
                    try
                        set r to \(evaluate(Self.probe))
                        if r is not missing value and r is not "" then
                            set found to found & (w as text) & sep & (t as text) & sep & r & linefeed
                        end if
                    on error message
                        if message contains "JavaScript" then set refusal to message
                    end try
                end repeat
            end repeat
            if found is "" and refusal is not "" then error refusal
            return found
        end tell
        end timeout
        """
    }

    func actScript(window: Int, tab: Int, action: Action) -> String {
        """
        with timeout of 4 seconds
        tell application id "\(rawValue)"
            set w to \(window)
            set t to \(tab)
            \(evaluate(Self.script(for: action)))
        end tell
        end timeout
        """
    }

    /// The tab whose title matches the session's: the same one first, else one holding the other.
    static func match(_ listing: String, title: String) -> (window: Int, tab: Int)? {
        let wanted = title.lowercased()
        let rows = listing.split(whereSeparator: \.isNewline).compactMap { line -> (Int, Int, String)? in
            let parts = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard parts.count == 3, let window = Int(parts[0]), let tab = Int(parts[1]) else { return nil }
            return (window, tab, parts[2].lowercased())
        }
        guard !wanted.isEmpty else { return nil }
        let row =
            rows.first { $0.2 == wanted } ?? rows.first { $0.2.contains(wanted) || wanted.contains($0.2) }
        return row.map { ($0.0, $0.1) }
    }

    static func outcome(ofError message: String) -> Outcome {
        if message.contains("-1743") { return .denied }
        if message.contains("JavaScript") { return .scriptsOff }
        return .failed
    }

    /// Runs off the main thread: a browser with many tabs takes a moment to answer.
    func perform(_ action: Action, title: String) async -> Outcome {
        let listing = await Self.run(listScript)
        guard listing.ok else {
            Log.features.error("\(name, privacy: .public) tabs: \(listing.text, privacy: .public)")
            return Self.outcome(ofError: listing.text)
        }
        guard let found = Self.match(listing.text, title: title) else {
            let tabs = listing.text.split(whereSeparator: \.isNewline).count
            Log.features.error("\(name, privacy: .public): no match among \(tabs, privacy: .public) tabs with media")
            return .notFound
        }
        let result = await Self.run(actScript(window: found.window, tab: found.tab, action: action))
        guard result.ok else {
            Log.features.error("\(name, privacy: .public) command: \(result.text, privacy: .public)")
            return Self.outcome(ofError: result.text)
        }
        return result.text.hasPrefix("ok") ? .done : .notFound
    }

    private static func run(_ source: String) async -> (ok: Bool, text: String) {
        await Task.detached(priority: .userInitiated) { () -> (ok: Bool, text: String) in
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/osascript")
            process.arguments = ["-e", source]
            let output = Pipe()
            let errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            do { try process.run() } catch { return (false, "") }
            let out = output.fileHandleForReading.readDataToEndOfFile()
            let err = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let ok = process.terminationStatus == 0
            return (ok, String(decoding: ok ? out : err, as: UTF8.self))
        }.value
    }
}
