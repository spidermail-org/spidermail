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
