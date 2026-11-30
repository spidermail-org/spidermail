import Foundation
import Testing
@testable import SpiderPrivacy

@Suite struct LinkCleanerTests {
    let cleaner = LinkCleaner()

    @Test func removesTrackingParamsKeepsOthers() {
        let url = URL(string: "https://shop.example/sale?id=42&utm_source=mail&utm_medium=email&_hsenc=p2AN&color=red#top")!
        let result = cleaner.clean(url)
        #expect(result.url.absoluteString == "https://shop.example/sale?id=42&color=red#top")
        #expect(result.removed == ["utm_source", "utm_medium", "_hsenc"])
    }

    @Test func dropsQuestionMarkWhenNothingLeft() {
        let result = cleaner.clean(URL(string: "https://papier.example/autumn?utm_source=nl&mc_eid=8f3a")!)
        #expect(result.url.absoluteString == "https://papier.example/autumn")
    }

    @Test func leavesCleanURLUntouched() {
        let url = URL(string: "https://example.com/a?q=utm")!
        #expect(cleaner.clean(url).changed == false)
        #expect(cleaner.clean(url).url == url)
    }

    @Test func caseInsensitive() {
        #expect(cleaner.isTracking("UTM_Campaign"))
        #expect(cleaner.isTracking("FBCLID"))
        #expect(!cleaner.isTracking("utmost"))
    }
}

@Suite struct TrackerScrubberTests {
    let scrubber = TrackerScrubber()

    @Test func removesKnownTrackerHost() {
        let html = #"<p>Hi</p><img src="https://papier.us1.list-manage.com/track/open.php?u=8f3a" alt=""><p>Bye</p>"#
        let result = scrubber.scrub(html: html)
        #expect(result.html == "<p>Hi</p><p>Bye</p>")
        #expect(result.removed.first?.reason == .knownTracker)
    }

    @Test func removesOneByOnePixelFromUnknownHost() {
        let html = #"<img width="1" height="1" src="https://anyone.example/o/abc123.gif">"#
        #expect(scrubber.scrub(html: html).removed.first?.reason == .tinyImage)
    }

    @Test func removesCSSSizedAndHiddenPixels() {
        let tiny = #"<img src="https://x.example/p.gif" style="width: 1px; height: 1px; border:0">"#
        let hidden = #"<img src='https://x.example/p.gif' style="display:none">"#
        #expect(scrubber.scrub(html: tiny).removed.first?.reason == .tinyImage)
        #expect(scrubber.scrub(html: hidden).removed.first?.reason == .hiddenImage)
    }

    @Test func keepsRealImages() {
        let html = #"<img src="https://cdn.papier.example/notebook.jpg" width="600" height="400" alt="Notebook">"#
        let result = scrubber.scrub(html: html)
        #expect(result.html == html)
        #expect(result.removed.isEmpty)
    }

    @Test func doesNotMatchLookalikeHost() {
        // "evil-list-manage.com" must not match the "list-manage.com" suffix.
        let html = #"<img src="https://evil-list-manage.com/a.png" width="300" height="200">"#
        #expect(scrubber.scrub(html: html).removed.isEmpty)
    }
}
