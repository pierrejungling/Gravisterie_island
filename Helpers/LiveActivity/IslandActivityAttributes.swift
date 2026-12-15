// SPDX-License-Identifier: MIT
import ActivityKit
import Foundation

/// What one of Gravisterie Island's modules shows in the system's Dynamic Island. The app and the
/// widget extension both compile this file, so they agree on the shape.
@available(macOS 27.3, *)
public struct IslandActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        /// An SF Symbol.
        public var symbol: String
        /// The short text beside it, such as "42 %".
        public var title: String
        /// 0...1 for a ring or a bar; nil when there is no progress to show.
        public var level: Double?
        /// A second line: the speed and the time left, for a download.
        public var detail: String?
        /// The name of what is going on, such as the file.
        public var caption: String?
        /// Shown instead of the title: the time left until this moment, ticking down.
        public var countdown: Date?
        /// Shown instead of the title: the time since this moment, ticking up.
        public var since: Date?

        public init(
            symbol: String, title: String, level: Double?, detail: String?, caption: String?,
            countdown: Date? = nil, since: Date? = nil
        ) {
            self.symbol = symbol
            self.title = title
            self.level = level
            self.detail = detail
            self.caption = caption
            self.countdown = countdown
            self.since = since
        }
    }

    /// The module that raised it, by its FeatureID raw value: it picks the colour and what a tap opens.
    public var feature: String

    public init(feature: String) { self.feature = feature }
}
