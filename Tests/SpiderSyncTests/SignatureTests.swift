import Foundation
import Testing
@testable import SpiderSync

@Suite struct SignatureTests {
    let me = MailAddress(name: "Me", address: "me@spider.test")
    let original = Data("""
        From: Elin <elin@northwind.example>\r
        To: me@spider.test\r
        Subject: Plans\r
        Message-ID: <plans@northwind.example>\r
        Date: Mon, 30 Nov 2026 09:00:00 +0000\r
        \r
        Lunch on Friday?\r

        """.utf8)

    @Test func newMessageStartsWithTheSignatureBelowSpace() {
        #expect(ComposeFactory.new(from: me, signature: "Nihal\n+00 000\n").text == "\n\n-- \nNihal\n+00 000")
        #expect(ComposeFactory.new(from: me, signature: "  ").text == "")
        #expect(ComposeFactory.new(from: me).text == "")
    }

    @Test func replyAndForwardPutItAboveTheQuote() throws {
        for kind in [ComposeFactory.Kind.reply, .replyAll, .forward] {
            let text = try ComposeFactory.make(kind, original: original, me: me, signature: "Nihal").text
            let sig = try #require(text.range(of: "\n\n-- \nNihal"))
            #expect(sig.lowerBound == text.startIndex, "\\(kind): signature first, you type above it")
            let quote = try #require(text.range(of: kind == .forward ? "Forwarded message" : "Lunch on Friday?"))
            #expect(sig.upperBound <= quote.lowerBound, "\\(kind): signature before the quoted message")
        }
        #expect(try ComposeFactory.make(.reply, original: original, me: me, signature: nil).text.contains("-- \n") == false)
    }
}
