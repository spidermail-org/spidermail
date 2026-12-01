import Foundation
import SpiderStore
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

    /// The whole Ask AI path: find the mail on this Mac, answer from it on this Mac, cite it.
    @Test func askFindsAndAnswersOnDevice() async throws {
        if let why = AppleOnDeviceProvider.unavailableReason { Issue.record("On-device model unavailable: \(why)"); return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spider-askai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try MailStore(path: dir.appendingPathComponent("mail.sqlite").path, key: .randomStoreKey())
        func m(_ uid: Int64, _ subject: String, from: String, name: String, text: String) -> (StoredMessage, String) {
            (StoredMessage(accountID: "a", mailbox: "INBOX", uid: uid, messageID: "<\(uid)@x>", subject: subject, fromName: name, fromAddress: from,
                           date: Date().addingTimeInterval(-Double(uid) * 3600), snippet: String(text.prefix(80))), text)
        }
        let all = [
            m(1, "Dinner on Saturday?", from: "sam@friends.example", name: "Sam Patel", text: "Are you both free for dinner on Saturday at 7pm? There is a new Thai place downtown I want to try."),
            m(2, "Invoice November", from: "billing@northwind.example", name: "Northwind", text: "Invoice 4411 for 1,200 EUR is due on 15 December."),
            m(3, "Standup notes", from: "leo@work.example", name: "Leo Brooks", text: "We moved the offsite to Lisbon in March."),
        ]
        try store.upsertThreaded(all.map(\.0))
        let found = try store.relevantMessages(for: "When is dinner with Sam?", accountIDs: ["a"])
        #expect(found.first?.subject == "Dinner on Saturday?")
        let mail = found.map { f in AIMail(from: "\(f.fromName) <\(f.fromAddress)>", date: f.date, subject: f.subject, text: all.first { $0.0.uid == f.uid }!.1) }
        let answer = try await MailAI(provider: AppleOnDeviceProvider()).ask("When is dinner with Sam?", mail: mail)
        print("ON-DEVICE ASK:", answer.text, "| cited:", answer.cited)
        #expect(answer.text.lowercased().contains("saturday") && answer.text.contains("7"))
        #expect(answer.cited == [0])
    }
}
