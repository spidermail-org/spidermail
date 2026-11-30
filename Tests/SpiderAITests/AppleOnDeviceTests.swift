import Foundation
import Testing
@testable import SpiderAI

/// Runs Apple's on-device model for real (no network). Opt-in: SPIDER_APPLE_AI=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_APPLE_AI"] == "1"), .timeLimit(.minutes(2)))
struct AppleOnDeviceTests {
    @Test func summarizeAndSuggestOnDevice() async throws {
        if let why = AppleOnDeviceProvider.unavailableReason {
            Issue.record("On-device model unavailable: \(why)")
            return
        }
        let ai = MailAI(provider: AppleOnDeviceProvider())
        let mail = AIMail(from: "Elin Lindqvist <elin@northwind.example>", date: Date(), subject: "Invoice 4411",
                          text: "Hi, invoice 4411 for 1,200 EUR is attached. Payment is due on 15 December. Could you confirm you received it?\n\nElin")
        let summary = try await ai.summarize([mail])
        print("ON-DEVICE SUMMARY:\n\(summary.text)")
        #expect(summary.text.contains("1,200") || summary.text.contains("1200") || summary.text.contains("4411"))
        let replies = try await ai.suggestReplies(to: [mail], myName: "Nihal").replies
        print("ON-DEVICE REPLIES:", replies)
        #expect(!replies.isEmpty)
    }
}
