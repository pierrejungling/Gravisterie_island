// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import Observation
import SwiftUI

/// What arrives in the Downloads folder: a download in progress as a live activity, from any app
/// that writes there (a browser, a mail attachment, AirDrop), and the latest files in the tab.
/// Read only: nothing here moves or deletes a file.
@MainActor
@Observable
public final class DownloadsFeature: NotchFeature {
    public let id = FeatureID.downloads
    public var phase: FeaturePhase = .stopped {
        didSet {
            guard (phase == .stopped) != (oldValue == .stopped) else { return }
            phase == .stopped ? stop() : start()
        }
    }

    /// A file still being written.
    public struct Download: Identifiable, Equatable, Sendable {
        public var id: String { path }
        var path: String
        var name: String
        var received: Int64
        var total: Int64?
        /// Bytes a second, over the last few seconds.
        var rate: Double = 0

        var fraction: Double? {
            guard let total, total > 0 else { return nil }
            return min(max(Double(received) / Double(total), 0), 1)
        }
    }

    /// A file in the folder.
    public struct Item: Identifiable, Equatable, Sendable {
        public var id: String { url.path }
        var url: URL
        var size: Int64
        var added: Date
    }

    private(set) var downloads: [Download] = []
    private(set) var recent: [Item] = []
    let folder: URL

    /// A file that has just arrived.
    @ObservationIgnored public var onActivity: ((Activity) -> Void)?
    /// What the closed notch keeps showing while something downloads.
    @ObservationIgnored public var onOngoing: ((Activity?) -> Void)?

    @ObservationIgnored private var source: DispatchSourceFileSystemObject?
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private var known: Set<String> = []
    @ObservationIgnored private var samples: [String: [(Date, Int64)]] = [:]
    /// The total each download's noted share gave, kept until the share changes: the browser
    /// rewrites it only now and then, while the file grows all the time.
    @ObservationIgnored private var estimates: [String: (fraction: Double, total: Int64)] = [:]
    @ObservationIgnored private var published = PublishedProgress()
    @ObservationIgnored private var subscription: Any?
    @ObservationIgnored private var shown: Activity?

    public init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }

    public var view: some View { DownloadsView(downloads: self) }

    // MARK: Watching

    private func start() {
        known = []
        scan(announcing: false)
        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        if descriptor >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .rename, .extend], queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.scan(announcing: true) } }
            source.setCancelHandler { Darwin.close(descriptor) }
            source.resume()
            self.source = source
        }
        // Browsers publish each download's progress on its file, as Finder's icons show it.
        let published = published
        subscription = Progress.addSubscriber(forFileURL: folder) { progress in
            published.add(progress)
            return { published.remove(progress) }
        }
    }

    private func stop() {
        source?.cancel()
        source = nil
        ticking?.cancel()
        ticking = nil
        if let subscription { Progress.removeSubscriber(subscription) }
        subscription = nil
        published.clear()
        downloads = []
        samples = [:]
        publish()
    }

    /// While something downloads, a reading every half second; otherwise only when the folder changes.
    private func keepTicking() {
        guard ticking == nil, !downloads.isEmpty else { return }
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                scan(announcing: true)
                if downloads.isEmpty {
                    ticking = nil
                    return
                }
            }
        }
    }

    /// The folder as it stands: what's still arriving, what's there, and what's new since last time.
    func scan(announcing: Bool) {
        let keys: [URLResourceKey] = [.fileSizeKey, .totalFileAllocatedSizeKey, .addedToDirectoryDateKey,
            .contentModificationDateKey, .isPackageKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        let now = Date.now
        var active: [Download] = []
        var items: [Item] = []
        for url in urls {
            if let partial = Self.partial(url) {
                var download = Download(path: url.path, name: partial.name, received: partial.received, total: partial.total)
                if let fraction = Self.fractionCompleted(url), fraction > 0.001, partial.received > 0 {
                    if estimates[url.path]?.fraction != fraction {
                        estimates[url.path] = (fraction, Int64((Double(partial.received) / fraction).rounded()))
                    }
                    download.total = max(estimates[url.path]!.total, partial.received)
                }
                if let progress = published.progress(near: url) {
                    if progress.total > 0 { download.total = progress.total }
                    download.received = max(download.received, progress.completed)
                }
                var history = (samples[url.path] ?? []).filter { now.timeIntervalSince($0.0) < 4 }
                history.append((now, download.received))
                samples[url.path] = history
                if let first = history.first, now.timeIntervalSince(first.0) > 0.4 {
                    download.rate = max(Double(download.received - first.1) / now.timeIntervalSince(first.0), 0)
                }
                active.append(download)
            } else {
                let values = try? url.resourceValues(forKeys: Set(keys))
                let size = Int64(values?.fileSize ?? values?.totalFileAllocatedSize ?? 0)
                let added = values?.addedToDirectoryDate ?? values?.contentModificationDate ?? .distantPast
                items.append(Item(url: url, size: size, added: added))
            }
        }
        // A file that grows under its own name, as curl writes one: downloading while it grows.
        for item in items where published.progress(near: item.url).map({ !$0.finished }) == true {
            let progress = published.progress(near: item.url)!
            active.append(
                Download(path: item.url.path, name: item.url.lastPathComponent, received: progress.completed,
                         total: progress.total > 0 ? progress.total : nil))
        }
        // A growing file counts as known only once it's done, so its arrival is told then.
        let names = Set(items.map(\.url.path).filter { path in !active.contains { $0.path == path } })
        if announcing {
            let arrived = items
                .filter { item in !known.contains(item.url.path) && !active.contains { $0.path == item.url.path } }
                .sorted { $0.added > $1.added }
            if let newest = arrived.first {
                onActivity?(
                    Activity(
                        feature: .downloads, symbol: "checkmark", title: "100 %", level: 1,
                        duration: .seconds(4), caption: Self.shortened(newest.url.lastPathComponent)))
            }
        }
        known = names
        samples = samples.filter { path, _ in active.contains { $0.path == path } }
        estimates = estimates.filter { path, _ in active.contains { $0.path == path } }
        downloads = active.sorted { $0.name < $1.name }
        recent = Array(items.sorted { $0.added > $1.added }.prefix(30))
        publish()
        keepTicking()
    }

    /// A download in progress, from how each app names one: Safari's `.download` package (with its
    /// sizes inside), Chrome's `.crdownload`, Firefox's `.part`, and a few others.
    nonisolated static func partial(_ url: URL) -> (name: String, received: Int64, total: Int64?)? {
        let ext = url.pathExtension.lowercased()
        guard ["download", "crdownload", "part", "partial", "opdownload", "downloading"].contains(ext) else {
            return nil
        }
        let name = url.deletingPathExtension().lastPathComponent
        // Safari and Chrome note the share received on the file, for Finder's progress bar: the
        // total follows from it.
        func withTotal(_ received: Int64, _ total: Int64?) -> (String, Int64, Int64?) {
            if let total { return (name, received, total) }
            guard let fraction = fractionCompleted(url), fraction > 0.001, received > 0 else { return (name, received, nil) }
            return (name, received, Int64((Double(received) / fraction).rounded()))
        }
        if ext == "download" {
            let info = url.appending(path: "Info.plist")
            let plist = (try? Data(contentsOf: info)).flatMap {
                try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
            }
            let received = (plist?["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.int64Value
            let total = (plist?["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.int64Value
            let inside = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey]))?
                .filter { $0.lastPathComponent != "Info.plist" }
                .compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }
                .reduce(0, +)
            return withTotal(received ?? Int64(inside ?? 0), total.flatMap { $0 > 0 ? $0 : nil })
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 } ?? 0
        return withTotal(Int64(size), nil)
    }

    /// The `com.apple.progress.fractionCompleted` attribute a browser keeps on a download, written
    /// with the system's decimal separator ("0,257" in French).
    nonisolated static func fractionCompleted(_ url: URL) -> Double? {
        let name = "com.apple.progress.fractionCompleted"
        var buffer = [UInt8](repeating: 0, count: 64)
        let count = getxattr(url.path, name, &buffer, buffer.count, 0, 0)
        guard count > 0 else { return nil }
        let text = String(decoding: buffer.prefix(count), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            .replacingOccurrences(of: ",", with: ".")
        return Double(text).map { min(max($0, 0), 1) }
    }

    // MARK: The live activity

    /// All the downloads as one: the share received, the speed, and what's coming.
    nonisolated static func activity(for downloads: [Download]) -> Activity? {
        guard !downloads.isEmpty else { return nil }
        let received = downloads.reduce(0) { $0 + $1.received }
        let totals = downloads.compactMap(\.total)
        let known = totals.count == downloads.count ? totals.reduce(0, +) : nil
        let fraction = known.map { $0 > 0 ? min(Double(received) / Double($0), 1) : 0 }
        let rate = downloads.reduce(0) { $0 + $1.rate }
        // Until the size is known, 0 %: the island shows a share, never a weight.
        let title = "\(Int(((fraction ?? 0) * 100).rounded(.down))) %"
        var detail: String?
        if rate > 1024 {
            detail = "\(bytes(Int64(rate)))/s"
            if let known, known > received {
                let left = Double(known - received) / rate
                detail! += " · " + duration(left)
            }
        }
        let caption = downloads.count == 1 ? shortened(downloads[0].name) : "\(downloads.count) fichiers"
        return Activity(
            feature: .downloads, symbol: "arrow.down", title: title, level: fraction ?? 0, duration: .seconds(0),
            detail: detail, caption: caption)
    }

    private func publish() {
        let activity = Self.activity(for: downloads)
        guard activity != shown else { return }
        shown = activity
        onOngoing?(activity)
    }

    nonisolated static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file))
    }

    nonisolated static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.up))
        if total >= 3600 { return "\(total / 3600) h \(String(format: "%02d", total % 3600 / 60))" }
        if total >= 60 { return "\(total / 60) min" }
        return "\(max(total, 1)) s"
    }

    /// A long name cut in the middle, keeping its end, where the version and extension are.
    nonisolated static func shortened(_ name: String, limit: Int = 22) -> String {
        guard name.count > limit else { return name }
        let tail = limit / 3
        return "\(name.prefix(limit - tail - 1))…\(name.suffix(tail))"
    }

    // MARK: Actions

    func open(_ item: Item) { NSWorkspace.shared.open(item.url) }
    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    func openFolder() { NSWorkspace.shared.open(folder) }

    /// For tests and pictures of the tab.
    func show(downloads: [Download], recent: [Item]) {
        self.downloads = downloads
        self.recent = recent
    }
}

/// The progress browsers publish on the files they download, kept by the file it names. Published
/// from any thread, so it holds its own lock.
final class PublishedProgress: @unchecked Sendable {
    struct Reading {
        var completed: Int64
        var total: Int64
        var finished: Bool
    }

    private let lock = NSLock()
    private var items: [ObjectIdentifier: Progress] = [:]

    func add(_ progress: Progress) { lock.withLock { items[ObjectIdentifier(progress)] = progress } }
    func remove(_ progress: Progress) { lock.withLock { _ = items.removeValue(forKey: ObjectIdentifier(progress)) } }
    func clear() { lock.withLock { items = [:] } }

    /// The progress published on `url`, or on the file it will become.
    func progress(near url: URL) -> Reading? {
        let path = url.path
        let bare = url.deletingPathExtension().path
        return lock.withLock {
            items.values.first { progress in
                guard let file = progress.fileURL?.path else { return false }
                return file == path || file == bare || file.hasPrefix(path + "/")
            }
            .map { Reading(completed: $0.completedUnitCount, total: $0.totalUnitCount, finished: $0.isFinished) }
        }
    }
}
