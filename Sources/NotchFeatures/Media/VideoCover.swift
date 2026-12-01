// SPDX-License-Identifier: MIT
import Foundation
import NotchCore

/// A YouTube video's thumbnail, for the times macOS gives no cover for it. The browser is only asked
/// for its tabs' titles and addresses (no JavaScript), and the one network request goes to YouTube's
/// image server, built from a checked video identifier: nothing else from a page decides where it goes.
enum VideoCover {
    /// The video's identifier in a YouTube address, nil for anything else.
    static func youTubeID(in address: String) -> String? {
        guard let url = URLComponents(string: address), url.scheme == "https", let host = url.host?.lowercased()
        else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        let id: String? =
            switch host {
            case "youtu.be": parts.first
            case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com":
                if parts.first == "watch" {
                    url.queryItems?.first { $0.name == "v" }?.value
                } else if ["shorts", "live", "embed"].contains(parts.first ?? ""), parts.count > 1 {
                    parts[1]
                } else {
                    nil
                }
            default: nil
            }
        guard let id, id.wholeMatch(of: /[A-Za-z0-9_-]{11}/) != nil else { return nil }
        return id
    }

    static func thumbnail(of id: String) -> URL { URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")! }

    /// One line per tab: its address, a tabulation, its title.
    static func listScript(_ browser: BrowserPlayer) -> String {
        let title = browser == .safari ? "name" : "title"
        return """
            set sep to (character id 9)
            with timeout of 4 seconds
            tell application id "\(browser.rawValue)"
                set found to ""
                repeat with w from 1 to count of windows
                    set n to 0
                    try
                        set n to count of tabs of window w
                    end try
                    repeat with t from 1 to n
                        try
                            set found to found & (URL of tab t of window w) & sep & (\(title) of tab t of window w) & linefeed
                        end try
                    end repeat
                end repeat
                return found
            end tell
            end timeout
            """
    }

    /// The video playing under `title`: a YouTube tab names itself after its video.
    static func video(in listing: String, title: String) -> String? {
        let wanted = title.lowercased()
        guard !wanted.isEmpty else { return nil }
        for line in listing.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[1].lowercased().contains(wanted), let id = youTubeID(in: parts[0])
            else { continue }
            return id
        }
        return nil
    }

    static func fetch(title: String, in browser: BrowserPlayer) async -> Data? {
        let listing = await BrowserPlayer.run(listScript(browser))
        guard listing.ok else {
            Log.features.error("\(browser.name, privacy: .public) addresses: \(listing.text, privacy: .public)")
            return nil
        }
        guard let id = video(in: listing.text, title: title) else { return nil }
        let session = URLSession(configuration: .ephemeral)  // no cookies, nothing kept
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: thumbnail(of: id))
        request.timeoutInterval = 6
        guard let (data, response) = try? await session.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200, data.count < 2_000_000
        else { return nil }
        return data
    }
}
