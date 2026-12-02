// SPDX-License-Identifier: MIT
import Foundation
import NotchTheme
import Testing

@testable import NotchFeatures

@MainActor
struct LookOverridesTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "Look-\(UUID().uuidString)")
    private let defaults = UserDefaults(suiteName: "Look.\(UUID().uuidString)")!
    /// Midday and the middle of the night in Spa in December.
    private let noon = Date(timeIntervalSince1970: 1_796_212_800)  // 2026-12-02 12:00 UTC
    private let night = Date(timeIntervalSince1970: 1_796_256_000)  // 2026-12-03 00:00 UTC

    private func made(now: @escaping () -> Date, applied: @escaping (URL) -> Void = { _ in }) throws -> LookOverrides {
        let page = root.appending(path: "page")
        try FileManager.default.createDirectory(at: page.appending(path: "inner"), withIntermediateDirectories: true)
        let html = "<script>window.GV_FORCE=null;/*GVFORCE*/ var x = 1;</script>"
        try html.write(to: page.appending(path: "inner/index.html"), atomically: true, encoding: .utf8)
        try html.write(to: page.appending(path: "page.html"), atomically: true, encoding: .utf8)
        let saver = root.appending(path: "saver")
        try FileManager.default.createDirectory(at: saver, withIntermediateDirectories: true)
        try html.write(to: saver.appending(path: "page.html"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: root.appending(path: "wallpaper"), withIntermediateDirectories: true)
        let look = LookOverrides(
            defaults: defaults, wallpaperFolder: root.appending(path: "wallpaper"),
            isDay: { DayNight.isDay(at: $0) }, now: now, applyWallpaper: applied)
        look.setFolder(page, for: .animated)
        look.setFolder(saver, for: .saver)
        return look
    }

    private func read(_ path: String) -> String? { try? String(contentsOf: root.appending(path: path), encoding: .utf8) }

    @Test func theSunDecidesWhenNothingIsHeld() throws {
        #expect(DayNight.isDay(at: noon) && !DayNight.isDay(at: night))
        let look = try made(now: { noon })
        #expect(look.animated == .auto && look.wallpaper == .auto)
    }

    @Test func aHeldPageIsWrittenBesideItAndInTheFoldersWithPagesInside() throws {
        let look = try made(now: { noon })
        look.choose(.nuit, for: .animated)
        #expect(look.animated == .nuit)
        for path in ["page/gv-mode.js", "page/inner/gv-mode.js"] {
            let text = try #require(read(path))
            #expect(text.contains("GV_FORCE={") && text.contains("mode:\"nuit\""), "\(path)")
        }
        look.choose(.auto, for: .animated)
        #expect(read("page/gv-mode.js") == "window.GV_FORCE=null;\n")
    }

    @Test func theChoiceIsAlsoWrittenInsideThePageForAScreenSaverThatStartsFresh() throws {
        let look = try made(now: { noon })
        look.choose(.nuit, for: .animated)
        let page = try #require(read("page/page.html"))
        #expect(page.contains("mode:\"nuit\"};/*GVFORCE*/") && page.contains("var x = 1;"), "only the marker changes")
        look.choose(.auto, for: .animated)
        #expect(try #require(read("page/page.html")).contains("window.GV_FORCE=null;/*GVFORCE*/"))
    }

    @Test func aHeldChoiceIsKeptWithWhatTheSunSaidAndWhenItEndsForLilt() throws {
        let look = try made(now: { noon })
        look.choose(.nuit, for: .animated)
        let parts = try #require(defaults.string(forKey: "look.animated")).split(separator: ":")
        #expect(parts.count == 3 && parts[0] == "nuit" && parts[1] == "jour")
        let end = try #require(Double(parts[2]))
        #expect(end > noon.timeIntervalSince1970 && end < noon.timeIntervalSince1970 + 6 * 3600, "the coming sunset")
    }

    @Test func theScreenSaverAndThePageAreHeldApartFromEachOther() throws {
        let look = try made(now: { noon })
        look.choose(.nuit, for: .saver)
        #expect(look.saver == .nuit && look.animated == .auto)
        #expect(read("saver/gv-mode.js")?.contains("nuit") == true)
        #expect(read("page/gv-mode.js") == nil, "the other page is left alone")
        #expect(look.until(.saver) != nil && look.until(.animated) == nil)
    }

    @Test func theDesktopIsHeldThroughItsHourlyScript() throws {
        var applied = 0
        let look = try made(now: { noon }, applied: { _ in applied += 1 })
        look.choose(.jour, for: .wallpaper)
        #expect(read("wallpaper/force.txt") == "jour" && applied == 1)
        look.choose(.auto, for: .wallpaper)
        #expect(read("wallpaper/force.txt") == nil && applied == 2, "back to the sun, and applied at once")
    }

    @Test func aChoiceEndsWhenTheSunRisesOrSets() throws {
        var clock = noon
        let look = try made(now: { clock })
        look.choose(.nuit, for: .animated)
        look.choose(.nuit, for: .wallpaper)
        clock = noon.addingTimeInterval(600)
        look.refresh()
        #expect(look.animated == .nuit && look.wallpaper == .nuit, "still the same day")
        clock = night
        look.refresh()
        #expect(look.animated == .auto && look.wallpaper == .auto, "the sun has set: it decides again")
        #expect(read("page/gv-mode.js") == "window.GV_FORCE=null;\n")
    }

    @Test func aChoiceSurvivesARelaunchUntilTheSunChanges() throws {
        let look = try made(now: { noon })
        look.choose(.nuit, for: .animated)
        let again = LookOverrides(
            defaults: defaults, wallpaperFolder: root.appending(path: "wallpaper"),
            isDay: { DayNight.isDay(at: $0) }, now: { noon }, applyWallpaper: { _ in })
        #expect(again.animated == .nuit)
        let later = LookOverrides(
            defaults: defaults, wallpaperFolder: root.appending(path: "wallpaper"),
            isDay: { DayNight.isDay(at: $0) }, now: { night }, applyWallpaper: { _ in })
        #expect(later.animated == .auto)
    }
}
