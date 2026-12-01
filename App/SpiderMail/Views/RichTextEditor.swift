import AppKit
import SpiderSync
import SwiftUI

/// The compose text view: rich text limited to what we can send safely. Pasting always pastes
/// plain text (no fonts, colours, tables or images from web pages), images cannot be dropped in,
/// and Return continues a list.
final class ComposeTextView: NSTextView {
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }

    override func insertNewline(_ sender: Any?) {
        guard let storage = textStorage else { return super.insertNewline(sender) }
        let string = storage.string as NSString
        let paragraph = string.paragraphRange(for: selectedRange())
        let list = paragraph.length > 0 && paragraph.location < storage.length
            ? storage.attribute(.spiderList, at: paragraph.location, effectiveRange: nil) as? String : nil
        guard let list else { return super.insertNewline(sender) }
        let line = string.substring(with: paragraph).trimmingCharacters(in: .newlines)
        let prefixLength = (line.firstMatch(of: RichTextConversion.listPrefix).map { String(line[$0.range]) } ?? "").utf16.count
        if (line as NSString).length <= prefixLength {
            // Return on an empty item ends the list.
            replaceParagraph(paragraph, removingPrefix: prefixLength)
            return
        }
        super.insertNewline(sender)
        let prefix = list == "bullet" ? "• " : "1. "
        insertText(NSAttributedString(string: prefix, attributes: RichTextConversion.baseAttributes(list: list)), replacementRange: selectedRange())
        typingAttributes = RichTextConversion.baseAttributes(list: list)
        renumberLists()
    }

    private func replaceParagraph(_ paragraph: NSRange, removingPrefix length: Int) {
        guard let storage = textStorage else { return }
        let prefix = NSRange(location: paragraph.location, length: length)
        if shouldChangeText(in: paragraph, replacementString: nil) {
            storage.beginEditing()
            storage.replaceCharacters(in: prefix, with: "")
            let rest = NSRange(location: paragraph.location, length: paragraph.length - length)
            storage.removeAttribute(.spiderList, range: rest)
            storage.removeAttribute(.paragraphStyle, range: rest)
            storage.endEditing()
            didChangeText()
        }
        typingAttributes = RichTextConversion.baseAttributes()
    }

    /// Numbers each run of numbered paragraphs 1, 2, 3...
    func renumberLists() {
        guard let storage = textStorage else { return }
        var location = 0
        var number = 0
        var edits: [(NSRange, String)] = []
        while location < storage.length {
            let string = storage.string as NSString
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            let list = storage.attribute(.spiderList, at: paragraph.location, effectiveRange: nil) as? String
            if list == "numbered" {
                number += 1
                let line = string.substring(with: paragraph)
                if let match = line.firstMatch(of: try! Regex(#"^\d+\.\s"#)) {
                    let old = String(line[match.range])
                    let new = "\(number). "
                    if old != new { edits.append((NSRange(location: paragraph.location, length: (old as NSString).length), new)) }
                }
            } else {
                number = 0
            }
            location = NSMaxRange(paragraph)
        }
        for (range, text) in edits.reversed() where shouldChangeText(in: range, replacementString: text) {
            storage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: RichTextConversion.baseAttributes(list: "numbered")))
            didChangeText()
        }
    }
}

/// What the format bar acts on: the compose window's text view.
@MainActor
final class RichTextController: ObservableObject {
    weak var textView: ComposeTextView?

    private var base: NSFont { RichTextConversion.baseFont }

    func toggleTrait(_ trait: NSFontTraitMask) {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let fm = NSFontManager.shared
        let range = tv.selectedRange()
        if range.length == 0 {
            var attrs = tv.typingAttributes
            let font = attrs[.font] as? NSFont ?? base
            attrs[.font] = fm.traits(of: font).contains(trait) ? fm.convert(font, toNotHaveTrait: trait) : fm.convert(font, toHaveTrait: trait)
            tv.typingAttributes = attrs
            return
        }
        var all = true
        storage.enumerateAttribute(.font, in: range) { value, _, _ in
            if !fm.traits(of: (value as? NSFont) ?? self.base).contains(trait) { all = false }
        }
        edit(range) {
            storage.enumerateAttribute(.font, in: range) { value, r, _ in
                let font = (value as? NSFont) ?? self.base
                storage.addAttribute(.font, value: all ? fm.convert(font, toNotHaveTrait: trait) : fm.convert(font, toHaveTrait: trait), range: r)
            }
        }
    }

    func toggleLine(_ key: NSAttributedString.Key) {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let range = tv.selectedRange()
        if range.length == 0 {
            var attrs = tv.typingAttributes
            attrs[key] = ((attrs[key] as? Int) ?? 0) == 0 ? NSUnderlineStyle.single.rawValue : nil
            tv.typingAttributes = attrs
            return
        }
        var all = true
        storage.enumerateAttribute(key, in: range) { value, _, _ in if ((value as? Int) ?? 0) == 0 { all = false } }
        edit(range) {
            if all { storage.removeAttribute(key, range: range) } else { storage.addAttribute(key, value: NSUnderlineStyle.single.rawValue, range: range) }
        }
    }

    /// Links the selection (or inserts the address as a linked text when nothing is selected).
    /// Only http, https and mailto are accepted.
    @discardableResult
    func setLink(_ address: String) -> Bool {
        guard let tv = textView, let storage = tv.textStorage else { return false }
        var raw = address.trimmingCharacters(in: .whitespaces)
        if !raw.contains(":") { raw = raw.contains("@") ? "mailto:" + raw : "https://" + raw }
        guard let safe = RichText.safeLink(raw), let url = URL(string: safe) else { return false }
        let range = tv.selectedRange()
        if range.length == 0 {
            var attrs = tv.typingAttributes
            attrs[.link] = url
            tv.insertText(NSAttributedString(string: address.trimmingCharacters(in: .whitespaces), attributes: attrs), replacementRange: range)
        } else {
            edit(range) { storage.addAttribute(.link, value: url, range: range) }
        }
        return true
    }

    func removeLink() {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let range = tv.selectedRange()
        guard range.length > 0 else { return }
        edit(range) { storage.removeAttribute(.link, range: range) }
    }

    /// Turns the selected paragraphs into list items of `kind`, or back into paragraphs if they
    /// already are.
    func toggleList(_ kind: String) {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let string = storage.string as NSString
        let whole = string.paragraphRange(for: tv.selectedRange())
        var paragraphs: [NSRange] = []
        var location = whole.location
        repeat {
            let p = string.paragraphRange(for: NSRange(location: location, length: 0))
            paragraphs.append(p)
            location = NSMaxRange(p)
        } while location < NSMaxRange(whole)
        let allAlready = paragraphs.allSatisfy { p in
            p.length > 0 && p.location < storage.length && storage.attribute(.spiderList, at: p.location, effectiveRange: nil) as? String == kind
        }
        edit(whole) {
            for p in paragraphs.reversed() {
                let line = (storage.string as NSString).substring(with: p)
                let old = line.firstMatch(of: RichTextConversion.listPrefix).map { (String(line[$0.range]) as NSString).length } ?? 0
                let hasList = p.length > 0 && p.location < storage.length && storage.attribute(.spiderList, at: p.location, effectiveRange: nil) != nil
                let removeLength = hasList ? old : 0
                storage.replaceCharacters(in: NSRange(location: p.location, length: removeLength), with: "")
                let rest = NSRange(location: p.location, length: p.length - removeLength)
                storage.removeAttribute(.spiderList, range: rest)
                storage.removeAttribute(.paragraphStyle, range: rest)
                if !allAlready {
                    let prefix = kind == "bullet" ? "• " : "1. "
                    storage.insert(NSAttributedString(string: prefix, attributes: RichTextConversion.baseAttributes(list: kind)), at: p.location)
                    let styled = NSRange(location: p.location, length: rest.length + (prefix as NSString).length)
                    storage.addAttribute(.spiderList, value: kind, range: styled)
                    storage.addAttribute(.paragraphStyle, value: RichTextConversion.baseAttributes(list: kind)[.paragraphStyle]!, range: styled)
                }
            }
        }
        tv.renumberLists()
    }

    /// The selection, or all text when nothing is selected, for an AI rewrite.
    func rewriteTarget() -> (NSRange, String)? {
        guard let tv = textView else { return nil }
        let range = tv.selectedRange().length > 0 ? tv.selectedRange() : NSRange(location: 0, length: (tv.string as NSString).length)
        return (range, (tv.string as NSString).substring(with: range))
    }

    /// Inserts plain text at the cursor (undoable).
    func insertPlain(_ text: String) {
        guard let tv = textView else { return }
        tv.insertText(NSAttributedString(string: text, attributes: RichTextConversion.baseAttributes()), replacementRange: tv.selectedRange())
    }

    /// Replaces a range with plain text (undoable).
    func replace(_ range: NSRange, with text: String) {
        guard let tv = textView, NSMaxRange(range) <= (tv.string as NSString).length else { return }
        tv.insertText(NSAttributedString(string: text, attributes: RichTextConversion.baseAttributes()), replacementRange: range)
    }

    /// Removes every style from the selection (text stays).
    func clearFormatting() {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let range = tv.selectedRange()
        guard range.length > 0 else { tv.typingAttributes = RichTextConversion.baseAttributes(); return }
        edit(range) {
            for key: NSAttributedString.Key in [.link, .underlineStyle, .strikethroughStyle] { storage.removeAttribute(key, range: range) }
            storage.addAttribute(.font, value: RichTextConversion.baseFont, range: range)
        }
    }

    private func edit(_ range: NSRange, _ body: () -> Void) {
        guard let tv = textView, let storage = tv.textStorage, tv.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        body()
        storage.endEditing()
        tv.didChangeText()
    }
}

/// SwiftUI wrapper. `text` is updated on every change (the compose window autosaves it).
struct RichTextEditor: NSViewRepresentable {
    @Binding var text: NSAttributedString
    let controller: RichTextController

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ComposeTextView.scrollableTextView()
        scroll.drawsBackground = false
        let tv = ComposeTextView(frame: .zero)
        tv.isRichText = true
        tv.importsGraphics = false
        tv.allowsImageEditing = false
        tv.allowsUndo = true
        tv.isAutomaticLinkDetectionEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.usesFontPanel = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 12, height: 10)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.typingAttributes = RichTextConversion.baseAttributes()
        tv.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue,
                                 .cursor: NSCursor.pointingHand]
        tv.textStorage?.setAttributedString(text)
        tv.delegate = context.coordinator
        scroll.documentView = tv
        controller.textView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? ComposeTextView, !context.coordinator.editing,
              tv.attributedString() != text else { return }
        tv.textStorage?.setAttributedString(text)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichTextEditor
        var editing = false
        init(_ parent: RichTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            editing = true
            parent.text = tv.attributedString()
            editing = false
        }

        /// Links in the editor are for editing, not following: clicking one does nothing.
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool { true }
    }
}

/// The formatting buttons above the compose text.
struct FormatBar: View {
    @ObservedObject var controller: RichTextController
    @State private var linkPrompt = false
    @State private var linkText = ""
    @State private var linkError = false

    var body: some View {
        HStack(spacing: 2) {
            button("bold", "Bold (⌘B)") { controller.toggleTrait(.boldFontMask) }.keyboardShortcut("b")
            button("italic", "Italic (⌘I)") { controller.toggleTrait(.italicFontMask) }.keyboardShortcut("i")
            button("underline", "Underline (⌘U)") { controller.toggleLine(.underlineStyle) }.keyboardShortcut("u")
            button("strikethrough", "Strikethrough (⇧⌘X)") { controller.toggleLine(.strikethroughStyle) }
                .keyboardShortcut("x", modifiers: [.shift, .command])
            Divider().frame(height: 16).padding(.horizontal, 4)
            button("list.bullet", "Bulleted list (⇧⌘8)") { controller.toggleList("bullet") }.keyboardShortcut("8", modifiers: [.shift, .command])
            button("list.number", "Numbered list (⇧⌘7)") { controller.toggleList("numbered") }.keyboardShortcut("7", modifiers: [.shift, .command])
            Divider().frame(height: 16).padding(.horizontal, 4)
            button("link", "Add link (⌘K)") { linkText = ""; linkError = false; linkPrompt = true }.keyboardShortcut("k")
                .popover(isPresented: $linkPrompt) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("https://… or name@example.com", text: $linkText)
                            .frame(width: 260)
                            .onSubmit(apply)
                        if linkError { Text("Only web (https) and email links can be added.").font(.caption).foregroundStyle(.red) }
                        HStack {
                            Button("Remove Link") { controller.removeLink(); linkPrompt = false }
                            Spacer()
                            Button("Add", action: apply).keyboardShortcut(.defaultAction)
                        }
                    }
                    .padding(12)
                }
            button("textformat", "Clear formatting") { controller.clearFormatting() }
            Spacer()
            AIRewriteMenu(controller: controller)
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
    }

    private func apply() {
        if controller.setLink(linkText) { linkPrompt = false } else { linkError = true }
    }

    private func button(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 26, height: 22)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}
