// SPDX-License-Identifier: MIT
import Foundation
import Testing

@testable import NotchFeatures

struct LinkPreviewsTests {
    @Test func aLinkThatMayCarryASecretOnlyAsksForItsSite() {
        let ask = { LinkPreviews.pageToAsk(for: $0, saved: false)?.absoluteString }
        #expect(ask("https://example.org/boutique") == "https://example.org/boutique")
        #expect(ask("https://example.org/reset?token=abc") == "https://example.org/")
        #expect(ask("https://example.org/invite/9f8a7b6c5d4e3f2a1b0c9d8e") == "https://example.org/")
        #expect(ask("https://example.org/page#code") == "https://example.org/")
        #expect(ask("https://example.org/page?utm_source=x&fbclid=y") == "https://example.org/page")
        #expect(ask("https://youtu.be/abc?si=zz") == "https://youtu.be/abc")
        #expect(ask("https://www.youtube.com/watch?v=abc") == "https://www.youtube.com/watch?v=abc")
        #expect(LinkPreviews.pageToAsk(for: "https://example.org/a?ref=1", saved: true)?.query() == "ref=1")
    }

    @Test func onlyPublicSitesAreAsked() {
        for bad in [
            "http://localhost:4200/", "http://192.168.1.10/", "http://127.0.0.1/", "http://nas.local/",
            "https://user:pass@example.org/", "file:///etc/passwd", "http://router/",
        ] {
            #expect(LinkPreviews.pageToAsk(for: bad, saved: true) == nil, "\(bad)")
        }
    }

    @Test func aPageNamesItsPictureAndIcon() throws {
        let page = try #require(URL(string: "https://example.org/a/b"))
        let html = #"<meta property="og:image" content="/img/og.jpg?x=1&amp;y=2"><link rel="shortcut icon" href="f.ico"><link rel="apple-touch-icon" href="https://cdn.example.org/t.png">"#
        let found = LinkPreviews.images(in: html, page: page)
        #expect(found.picture?.absoluteString == "https://example.org/img/og.jpg?x=1&y=2")
        #expect(found.icon?.absoluteString == "https://cdn.example.org/t.png")
        #expect(LinkPreviews.images(in: "", page: page).icon?.absoluteString == "https://example.org/favicon.ico")
        #expect(LinkPreviews.images(in: #"<meta property="og:image" content="http://192.168.0.1/x.png">"#, page: page).picture == nil)
    }
}
