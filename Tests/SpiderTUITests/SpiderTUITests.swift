import Testing
@testable import SpiderTUI

@Suite struct TextWidthTests {
    @Test func widths() {
        #expect(TextWidth.of("abc") == 3)
        #expect(TextWidth.of("🪔") == 2)          // emoji
        #expect(TextWidth.of("😄") == 2)
        #expect(TextWidth.of("日本") == 4)         // CJK wide
        #expect(TextWidth.of("é") == 1)           // precomposed
        #expect(TextWidth.of("e\u{301}") == 1)    // e + combining accent: one character
        #expect(TextWidth.of("❤️") == 2)          // emoji via variation selector
        #expect(TextWidth.of("Förslag") == 7)
    }

    @Test func truncation() {
        #expect(TextWidth.truncate("Diwali plans 🪔", to: 20) == "Diwali plans 🪔")
        #expect(TextWidth.truncate("Diwali plans 🪔 and more", to: 15) == "Diwali plans …")
        #expect(TextWidth.of(TextWidth.truncate("日本語のテキスト", to: 7)) <= 7)
        #expect(TextWidth.truncate("abc", to: 0) == "")
    }

    @Test func wrapping() {
        #expect(TextWidth.wrap("Beta, are you and Anaya coming on Friday or Saturday?", to: 20)
                == ["Beta, are you and", "Anaya coming on", "Friday or Saturday?"])
        #expect(TextWidth.wrap("a\n\nb", to: 10) == ["a", "", "b"])
        let long = TextWidth.wrap("https://example.com/a-very-long-link-without-spaces", to: 12)
        #expect(long.allSatisfy { TextWidth.of($0) <= 12 })
        #expect(long.joined() == "https://example.com/a-very-long-link-without-spaces")
    }
}

@Suite struct CanvasTests {
    @Test func drawsAndClips() {
        var c = Canvas(width: 12, height: 2)
        c.text("Inbox", x: 0, y: 0)
        c.text("Diwali 🪔 plans", x: 0, y: 1, maxWidth: 10)
        #expect(c.plainText == "Inbox\nDiwali 🪔…")
        #expect(c.cell(x: 8, y: 1).continuation)   // right half of the emoji
    }

    @Test func ansiSetsStylesOnlyOnChange() {
        var c = Canvas(width: 4, height: 1)
        c.text("ab", x: 0, y: 0, style: Style(bold: true))
        let out = c.ansi
        #expect(out.hasPrefix("\u{1B}[H"))
        #expect(out.components(separatedBy: "\u{1B}[0;1m").count == 2)  // bold set once for both letters
    }
}

@Suite struct KeyParserTests {
    let p = KeyParser()
    @Test func keys() {
        #expect(p.parse(Array("jk".utf8)) == [.char("j"), .char("k")])
        #expect(p.parse([0x1B, 0x5B, 0x41, 0x1B, 0x5B, 0x42]) == [.up, .down])
        #expect(p.parse([0x1B, 0x4F, 0x43]) == [.right])                     // SS3 form
        #expect(p.parse([0x1B, 0x5B, 0x35, 0x7E, 0x1B, 0x5B, 0x5A]) == [.pageUp, .backTab])
        #expect(p.parse([0x0D, 0x09, 0x7F, 0x1B]) == [.enter, .tab, .backspace, .escape])
        #expect(p.parse([0x03]) == [.ctrl("c")])
        #expect(p.parse(Array("é😄".utf8)) == [.char("é"), .char("😄")])
        #expect(p.parse([0x1B, 0x5B, 0x39, 0x39, 0x7A]).isEmpty)   // unknown sequence is dropped, not typed
    }
}

@Suite struct TextEditorStateTests {
    @Test func typingAndLines() {
        var e = TextEditorState()
        e.insert("Hi Elin,\n\nPaid today.")
        #expect(e.text == "Hi Elin,\n\nPaid today.")
        e.backspace(); e.insert("!")
        #expect(e.text.hasSuffix("today!"))
        e.home(); e.backspace()   // joins with the empty line above
        #expect(e.text == "Hi Elin,\nPaid today!")
        e.up(); e.end(); e.newline(); e.insert("x")
        #expect(e.text == "Hi Elin,\nx\nPaid today!")
    }

    @Test func emojiAndDelete() {
        var e = TextEditorState("ab")
        e.end(); e.insert("😄")
        #expect(e.text == "ab😄")
        e.left(); e.left(); e.deleteForward()
        #expect(e.text == "a😄")
        e.home(); e.right(); e.deleteToLineStart()
        #expect(e.text == "😄")
    }

    @Test func wrappingKeepsTheCursorRight() {
        var e = TextEditorState("abcdefghij")   // 10 columns
        e.end()
        let l = e.layout(width: 4)
        #expect(l.rows == ["abcd", "efgh", "ij"])
        #expect(l.cursorRow == 2 && l.cursorCol == 2)
        e.home(); e.right(); e.right(); e.right(); e.right(); e.right()   // after "e"
        let m = e.layout(width: 4)
        #expect(m.cursorRow == 1 && m.cursorCol == 1)
        var full = TextEditorState("abcd")
        full.end()
        #expect(full.layout(width: 4).cursorRow == 1)   // a full row: cursor wraps to the next
        var wide = TextEditorState("日本語")
        wide.end()
        #expect(wide.layout(width: 4).rows == ["日本", "語"])
        var empty = TextEditorState("one\n\nthree")
        empty.down()
        #expect(empty.layout(width: 10).cursorRow == 1)
    }
}
