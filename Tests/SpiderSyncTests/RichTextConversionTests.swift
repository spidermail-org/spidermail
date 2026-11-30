import AppKit
import Foundation
import Testing
@testable import SpiderSync

@Suite struct RichTextConversionTests {
    typealias R = RichText.Run

    func roundTrip(_ r: RichText) -> RichText { RichTextConversion.richText(RichTextConversion.attributed(r)) }

    @Test func plainTextSurvivesExactly() {
        for text in ["", "one line", "a\n\nb\n", "Hi,\n\n-- \nNihal\n\nOn Mon, Elin wrote:\n> Invoice\n>\n> Thanks", "\n\nstart with blank lines"] {
            let back = roundTrip(RichText.fromPlain(text))
            #expect(back.plainText == text, "\(text.debugDescription)")
            #expect(back.isPlain)
        }
    }

    @Test func formattingAndListsComeBack() {
        let r = RichText([
            .init(.paragraph, [R("Hello "), R("bold", bold: true), R(" "), R("both", bold: true, italic: true),
                               R(" "), R("u", underline: true), R(" "), R("s", strikethrough: true), R(" "), R("site", link: "https://cafe.example/")]),
            .init(.bullet, [R("one")]), .init(.bullet, [R("two", bold: true)]),
            .init(.paragraph, []),
            .init(.numbered, [R("first")]), .init(.numbered, [R("second")]),
            .init(.quote, [R("quoted")]),
        ])
        #expect(roundTrip(r) == r)
        #expect(RichTextConversion.attributed(r).string.contains("1. first\n2. second"))
    }

    @Test func foreignAttributesAreIgnored() {
        // Whatever ends up in the editor (colours, other fonts, attachments), only our styles are read.
        let s = NSMutableAttributedString(string: "Red text with an image", attributes: [
            .foregroundColor: NSColor.red, .font: NSFont(name: "Times New Roman", size: 30) ?? NSFont.systemFont(ofSize: 30),
            .backgroundColor: NSColor.yellow, .link: URL(string: "javascript:alert(1)")!,
        ])
        let r = RichTextConversion.richText(s)
        #expect(r.isPlain)
        #expect(r.plainText == "Red text with an image")
        #expect(!r.html.contains("javascript") && !r.html.contains("color"))
    }
}
