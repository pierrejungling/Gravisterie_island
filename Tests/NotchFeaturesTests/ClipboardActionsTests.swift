// SPDX-License-Identifier: MIT
import Foundation
import Testing

@testable import NotchFeatures

struct ClipboardActionsTests {
    private func item(_ kind: ClipItem.Kind, _ text: String) -> ClipItem {
        ClipItem(kind: kind, text: text, copied: .now)
    }

    @Test func onlyALoneImageFileGoesBackAsAPicture() {
        #expect(item(.files, "/a/photo.JPG").imageFilePath == "/a/photo.JPG")
        #expect(item(.files, "/a/photo.png\n/a/other.png").imageFilePath == nil)
        #expect(item(.files, "/a/devis.pdf").imageFilePath == nil)
    }

    @Test func onlyWebAddressesOpen() {
        #expect(item(.link, " https://example.org/x ").webAddress != nil)
        #expect(item(.link, "file:///etc/passwd").webAddress == nil)
        #expect(item(.link, "javascript:alert(1)").webAddress == nil)
        #expect(item(.text, "https://example.org").webAddress == nil)
    }

    @Test func anImageFileShowsUnderImagesAndFiles() {
        let photo = item(.files, "/a/photo.heic")
        #expect(ClipFilter.images.includes(photo) && ClipFilter.files.includes(photo))
        #expect(!ClipFilter.links.includes(photo) && ClipFilter.all.includes(photo))
        #expect(!ClipFilter.images.includes(item(.files, "/a/one.png\n/a/two.png")))
    }
}
