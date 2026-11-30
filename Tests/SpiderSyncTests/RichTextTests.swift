import Foundation
import Testing
@testable import SpiderSync

@Suite struct RichTextTests {
    typealias R = RichText.Run

    @Test func plainStaysPlain() {
        let r = RichText.fromPlain("Hi Elin,\n\nPaid on Friday.\n\nOn Mon, Elin wrote:\n> Invoice attached\n>\n> Thanks")
        #expect(r.isPlain)
        #expect(r.plainText == "Hi Elin,\n\nPaid on Friday.\n\nOn Mon, Elin wrote:\n> Invoice attached\n>\n> Thanks")
        #expect(r.blocks.filter { $0.kind == .quote }.count == 3)
    }

    @Test func formattingMakesItRich() {
        #expect(!RichText([.init(.paragraph, [R("a", bold: true)])]).isPlain)
        #expect(!RichText([.init(.bullet, [R("a")])]).isPlain)
        #expect(!RichText([.init(.paragraph, [R("site", link: "https://x.example")])]).isPlain)
    }

    @Test func htmlIsSmallAndEscaped() {
        let r = RichText([
            .init(.paragraph, [R("Fish & chips "), R("<b>now</b>", bold: true), R(" "), R("menu", italic: true, link: "https://cafe.example/m?a=1&b=\"2\"")]),
            .init(.bullet, [R("one")]), .init(.bullet, [R("two", underline: true)]),
            .init(.numbered, [R("first", strikethrough: true)]),
            .init(.paragraph, []),
            .init(.quote, [R("quoted <x>")]),
        ])
        let html = r.html
        #expect(html.contains("<div>Fish &amp; chips <b>&lt;b&gt;now&lt;/b&gt;</b> <a href=\"https://cafe.example/m?a=1&amp;b=&quot;2&quot;\"><i>menu</i></a></div>"))
        #expect(html.contains("<ul><li>one</li><li><u>two</u></li></ul>"))
        #expect(html.contains("<ol><li><s>first</s></li></ol>"))
        #expect(html.contains("<div><br></div>"))
        #expect(html.contains("quoted &lt;x&gt;</blockquote>"))
        #expect(!html.contains("<script") && !html.contains("<img") && !html.contains("style=\"font"))
    }

    @Test func unsafeLinksAreDropped() {
        for bad in ["javascript:alert(1)", "data:text/html,<x>", "file:///etc/passwd", "https://", "  JavaScript:x"] {
            #expect(RichText.safeLink(bad) == nil, "\(bad)")
            #expect(!RichText([.init(.paragraph, [R("x", link: bad)])]).html.contains("href"))
        }
        #expect(RichText.safeLink("mailto:elin@northwind.example") != nil)
        #expect(RichText.safeLink("HTTPS://Cafe.example/") != nil)
    }

    @Test func plainAlternative() {
        let r = RichText([
            .init(.paragraph, [R("See "), R("the menu", link: "https://cafe.example/m"), R(" or "), R("https://cafe.example", link: "https://cafe.example")]),
            .init(.numbered, [R("a")]), .init(.numbered, [R("b")]), .init(.paragraph, []), .init(.numbered, [R("restart")]),
            .init(.bullet, [R("dot")]),
        ])
        #expect(r.plainText == "See the menu <https://cafe.example/m> or https://cafe.example\n1. a\n2. b\n\n1. restart\n• dot")
    }

    @Test func runsMergeAndOldDraftsStillDecode() throws {
        #expect(RichText([.init(.paragraph, [R("a", bold: true), R("b", bold: true), R(""), R("c")])]).blocks[0].runs
                == [R("ab", bold: true), R("c")])
        // Drafts saved before rich text have no "rich" key.
        let old = #"{"from":{"address":"me@spider.test"},"to":[],"cc":[],"bcc":[],"subject":"s","text":"t","attachments":[],"references":[],"messageID":"<a@b>"}"#
        let m = try OutgoingMessage.decoded(Data(old.utf8))
        #expect(m.rich == nil && m.text == "t")
    }
}
