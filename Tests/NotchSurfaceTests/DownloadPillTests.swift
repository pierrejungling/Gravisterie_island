// SPDX-License-Identifier: MIT
import AppKit
import NotchCore
import NotchTheme
import SwiftUI
import Testing

@testable import NotchSurface

/// A download in the island: its own blue ring and pill. With SNAPSHOT_DIR set, the PNGs go there as
/// download-pill, download-mark and download-done.
@MainActor
struct DownloadPillTests {
    private let download = Activity(
        feature: .downloads, symbol: "arrow.down", title: "42 %", level: 0.42, duration: .zero,
        detail: "8,4 Mo/s · 35 s", caption: "Blender-4.5.dmg")

    @Test func aDownloadHasItsOwnShape() {
        #expect(NotchMetrics.isDownload(download) && !NotchMetrics.isPrint(download))
        #expect(NotchMetrics.ownWidth(of: download) == DownloadPill.width(of: download))
        #expect(WingLayout.glyph(of: download, compact: true) == 19, "the small ring at the left of the camera")
    }

    @Test func drawsThePillAndTheMark() throws {
        let finished = Activity(
            feature: .downloads, symbol: "checkmark", title: "100 %", level: 1, duration: .zero, caption: "Blender-4.5.dmg")
        let both = VStack(spacing: 6) {
            DownloadPill(activity: download).frame(width: DownloadPill.width(of: download), height: 24)
                .background(Capsule().fill(.black))
            DownloadPill(activity: finished).frame(width: DownloadPill.width(of: finished), height: 24)
                .background(Capsule().fill(.black))
        }
        .padding(8).background(Color(white: 0.2))
        #expect(NotchSnapshotTests.render(both, size: CGSize(width: DownloadPill.width(of: download) + 16, height: 70), name: "download-pills") != nil)
        let pill = DownloadPill(activity: download)
            .frame(width: DownloadPill.width(of: download), height: 24)
            .background(Capsule().fill(.black))
            .padding(8).background(Color(white: 0.2))
        #expect(NotchSnapshotTests.render(pill, size: CGSize(width: DownloadPill.width(of: download) + 16, height: 40), name: "download-pill") != nil)
        let marks = HStack(spacing: 10) {
            ActivityMark(activity: download)
            ActivityMark(activity: Activity(feature: .downloads, symbol: "checkmark", title: "Fini", level: 1, duration: .zero))
        }
        .padding(8).background(Capsule().fill(.black)).padding(8).background(Color(white: 0.2))
        #expect(NotchSnapshotTests.render(marks, size: CGSize(width: 90, height: 51), name: "download-mark") != nil)
    }
}
