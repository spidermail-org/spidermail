import Foundation
import SpiderPrivacy
import SpiderStore
import SpiderSync
import SpiderTUI

extension TerminalUI {
    static let accent = Style(foreground: .cyan)
    static let dim = Style(dim: true)
    static let bold = Style(bold: true)

    func draw(width: Int, height: Int) -> Canvas {
        cursor = nil
        var c = Canvas(width: width, height: height)
        guard width >= 40, height >= 12 else {
            c.text("Make the window larger (at least 40×12).", x: 0, y: 0)
            return c
        }
        // Header.
        let title = model.isSearching ? "Search: \(model.searchText)" : model.title(of: model.selectedFolder)
        c.text("spider", x: 1, y: 0, style: Style(bold: true, foreground: .cyan))
        c.text(title, x: 9, y: 0, maxWidth: width - 30, style: Self.bold)
        let unread = model.unread[.allInboxes] ?? 0
        let right = unread > 0 ? "\(unread) unread" : ""
        c.text(right, x: width - TextWidth.of(right) - 1, y: 0, style: Self.dim)
        c.hline(x: 0, y: 1, width: width)

        // Panes: sidebar hides on narrow terminals; below 80 columns one of list/reader shows.
        let top = 2, bottom = height - 3
        let paneHeight = bottom - top + 1
        let showSidebar = width >= 110 || focus == .sidebar
        let sidebarWidth = showSidebar ? min(28, max(20, width / 6)) : 0
        let rest = width - sidebarWidth
        let narrow = rest < 80
        let listWidth = narrow ? ((focus == .reader || composing != nil) ? 0 : rest) : max(36, rest * 2 / 5)
        let readerWidth = rest - listWidth

        if sidebarWidth > 0 {
            drawSidebar(&c, x: 0, y: top, width: sidebarWidth - 1, height: paneHeight)
            c.vline(x: sidebarWidth - 1, y: top, height: paneHeight)
        }
        if listWidth > 0 {
            drawList(&c, x: sidebarWidth, y: top, width: listWidth - (readerWidth > 0 ? 1 : 0), height: paneHeight)
            if readerWidth > 0 { c.vline(x: sidebarWidth + listWidth - 1, y: top, height: paneHeight) }
        }
        if readerWidth > 0 {
            if composing != nil {
                drawCompose(&c, x: sidebarWidth + listWidth + 1, y: top, width: readerWidth - 2, height: paneHeight)
            } else {
                drawReader(&c, x: sidebarWidth + listWidth + 1, y: top, width: readerWidth - 2, height: paneHeight)
            }
        }

        // Status line.
        c.hline(x: 0, y: height - 2, width: width)
        drawStatus(&c, y: height - 1, width: width)
        if mode == .help { drawHelp(&c, width: width, height: height) }
        return c
    }

    // MARK: Sidebar

    func drawSidebar(_ c: inout Canvas, x: Int, y: Int, width: Int, height: Int) {
        let items = sidebarItems
        if sidebarIndex >= items.count || !isSelectable(items[sidebarIndex]) {
            sidebarIndex = items.firstIndex { isCurrent($0) } ?? items.firstIndex(where: isSelectable) ?? 0
        }
        for (row, item) in items.prefix(height).enumerated() {
            let ry = y + row
            if case .header = item.kind {
                c.text(item.title, x: x + 1, y: ry, maxWidth: width - 1, style: Self.dim)
                continue
            }
            let current = isCurrent(item)
            let count = item.count > 0 ? "\(item.count)" : ""
            let nameWidth = width - 2 - item.indent - (count.isEmpty ? 0 : TextWidth.of(count) + 1)
            c.text(item.title, x: x + item.indent, y: ry, maxWidth: nameWidth, style: current ? Self.bold : .plain)
            if !count.isEmpty { c.text(count, x: x + width - TextWidth.of(count) - 1, y: ry, style: Self.accent) }
            if row == sidebarIndex, focus == .sidebar {
                c.highlight(x: x, y: ry, width: width, style: Style(reverse: true))
            } else if current {
                c.highlight(x: x, y: ry, width: width, style: Style(background: .gray))
            }
        }
    }

    // MARK: List

    func drawList(_ c: inout Canvas, x: Int, y: Int, width: Int, height: Int) {
        var row = y
        if model.showsTabs {
            var tx = x + 1
            for (key, label, tab) in [("1", "Primary", MailCategory.primary), ("2", "Updates", .updates), ("3", "Promos", .promos)] {
                let count = model.tabCounts[tab] ?? 0
                let text = "\(label)\(count > 0 ? " \(count)" : "")"
                let on = model.inboxTab == tab
                tx += c.text(text, x: tx, y: row, style: on ? Style(bold: true, underline: true, foreground: .cyan) : Self.dim) + 2
                _ = key
            }
            row += 2
        }
        let messages = model.messages
        if messages.isEmpty {
            c.text(model.isSearching ? "No matches." : "No messages.", x: x + 1, y: row, style: Self.dim)
            return
        }
        let perItem = 3
        let visible = max(1, (y + height - row) / perItem)
        let selected = listIndex ?? 0
        if selected < listTop { listTop = selected }
        if selected >= listTop + visible { listTop = selected - visible + 1 }
        listTop = max(0, min(listTop, max(0, messages.count - visible)))

        for (offset, m) in messages.dropFirst(listTop).prefix(visible).enumerated() {
            let ry = row + offset * perItem
            let index = listTop + offset
            let conv = m.id.flatMap { model.conversationInfo[$0] }
            let unread = conv?.hasUnread ?? !m.seen
            let flagged = conv?.isFlagged ?? m.flagged
            let marker = flagged ? "⚑" : unread ? "●" : " "
            c.text(marker, x: x + 1, y: ry, style: flagged ? Style(foreground: .yellow) : Self.accent)
            let sender = m.fromName.isEmpty ? m.fromAddress : m.fromName
            let count = (conv?.count ?? 1) > 1 ? " \(conv!.count)" : ""
            let time = MailDate.short(m.date) + (m.hasAttachment == true ? " +" : "")
            let timeWidth = TextWidth.of(time)
            let nameWidth = width - 4 - timeWidth - 1
            let used = c.text(sender, x: x + 3, y: ry, maxWidth: nameWidth - TextWidth.of(count), style: unread ? Self.bold : .plain)
            if !count.isEmpty { c.text(count, x: x + 3 + used, y: ry, style: Self.dim) }
            c.text(time, x: x + width - timeWidth - 1, y: ry, style: unread ? Self.accent : Self.dim)
            let subject = m.subject.isEmpty ? "(no subject)" : m.subject
            let sw = c.text(subject, x: x + 3, y: ry + 1, maxWidth: width - 4, style: unread ? Self.bold : .plain)
            if sw + 6 < width - 4, !m.snippet.isEmpty {
                c.text(m.snippet, x: x + 3 + sw + 2, y: ry + 1, maxWidth: width - 4 - sw - 3, style: Self.dim)
            }
            if model.foundOnServer.contains(m.id ?? -1) {
                c.text("on server", x: x + width - 10, y: ry + 1, style: Self.dim)
            }
            if index == selected {
                let style = focus == .list ? Style(reverse: true) : Style(background: .gray)
                c.highlight(x: x, y: ry, width: width, style: style)
                c.highlight(x: x, y: ry + 1, width: width, style: style)
            }
        }
    }

    // MARK: Reader

    func drawReader(_ c: inout Canvas, x: Int, y: Int, width: Int, height: Int) {
        guard let message = model.selectedMessage else {
            c.text(model.selection.count > 1 ? "\(model.selection.count) messages selected" : "No message selected",
                   x: x, y: y, style: Self.dim)
            return
        }
        // Action hints, like buttons.
        var ax = x
        let canReply = model.canSend(from: message.accountID)
        for (key, label) in [("r", "Reply"), ("a", "Reply all"), ("f", "Forward"), ("e", "Archive"), ("#", "Trash"), ("s", message.flagged ? "Unflag" : "Flag")] {
            if !canReply && ["r", "a", "f"].contains(key) { continue }
            ax += c.text(" \(key) ", x: ax, y: y, style: Style(reverse: true)) + 1
            ax += c.text(label, x: ax, y: y, style: Self.dim) + 2
            if ax > x + width - 10 { break }
        }
        var lines: [(String, Style)] = []
        lines.append(("", .plain))
        lines.append((message.subject.isEmpty ? "(no subject)" : message.subject, Self.bold))
        lines.append(("", .plain))

        let thread = model.conversation.count > 1
            ? model.conversation.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
            : [message]
        for (i, m) in thread.enumerated() {
            if thread.count > 1 {
                if i > 0 { lines.append((String(repeating: "─", count: max(0, min(width, 40))), Self.dim)) }
                let who = model.isMine(m) ? "You" : (m.fromName.isEmpty ? m.fromAddress : m.fromName)
                lines.append(("\(who) · \(m.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "")", Self.bold))
            } else {
                lines.append(("From  \(m.fromName.isEmpty ? m.fromAddress : "\(m.fromName) <\(m.fromAddress)>")", Self.dim))
                if let date = m.date { lines.append(("Date  \(date.formatted(date: .long, time: .shortened))", Self.dim)) }
                if model.accounts.count > 1 { lines.append(("To    \(model.accountLabel(m.accountID))", Self.dim)) }
            }
            lines.append(("", .plain))
            guard let id = m.id, let body = model.conversationBodies[id] else {
                lines.append(("Loading…", Self.dim))
                continue
            }
            let full = body.text ?? body.html.flatMap { try? MailHTMLPipeline.plainText(fromHTML: $0) } ?? ""
            let split = QuotedText.split(full)
            let text = thread.count > 1 ? split.body : full
            for line in TextWidth.wrap(text.trimmingCharacters(in: .whitespacesAndNewlines), to: width) {
                lines.append((line, line.hasPrefix(">") ? Self.dim : .plain))
            }
            if thread.count > 1, split.quoted != nil { lines.append(("[quoted text hidden]", Self.dim)) }
            if let files = model.attachments[id], !files.isEmpty {
                lines.append(("", .plain))
                for f in files {
                    lines.append(("+ \(f.filename)  \(ByteCountFormatter.string(fromByteCount: Int64(f.size), countStyle: .file))", Self.accent))
                }
                lines.append(("Open or save attachments in the app.", Self.dim))
            }
            if body.trackersRemoved > 0 || body.remoteBlocked > 0 {
                var notes: [String] = []
                if body.trackersRemoved > 0 { notes.append("\(body.trackersRemoved) tracker\(body.trackersRemoved == 1 ? "" : "s") removed") }
                if body.remoteBlocked > 0 { notes.append("images not loaded") }
                lines.append(("", .plain))
                lines.append((notes.joined(separator: " · "), Self.dim))
            }
            lines.append(("", .plain))
        }
        let available = height - 1
        readerScroll = max(0, min(readerScroll, max(0, lines.count - available)))
        for (i, line) in lines.dropFirst(readerScroll).prefix(available).enumerated() {
            c.text(line.0, x: x, y: y + 1 + i, maxWidth: width, style: line.1)
        }
        if lines.count > available {
            let pct = Int(Double(readerScroll + available) / Double(lines.count) * 100)
            c.text(" \(min(pct, 100))% ", x: x + width - 6, y: y + height - 1, style: Self.dim)
        }
    }

    // MARK: Compose

    func drawCompose(_ c: inout Canvas, x: Int, y: Int, width: Int, height: Int) {
        guard var draft = composing else { return }
        c.text(draft.title, x: x, y: y, style: Self.bold)
        c.text("from \(draft.from)", x: x + TextWidth.of(draft.title) + 2, y: y, maxWidth: width - 12, style: Self.dim)
        var row = y + 2
        let labelWidth = 9
        for field in [ComposeState.Field.to, .cc, .bcc, .subject] {
            let on = draft.field == field
            c.text(field.label, x: x, y: row, style: on ? Style(bold: true, foreground: .cyan) : Self.dim)
            let state = draft.headers[field] ?? TextEditorState()
            let fieldWidth = width - labelWidth
            let layout = state.layout(width: 10_000)
            let text = layout.rows.first ?? ""
            // Keep the cursor visible in a long header: show the end of the line.
            let shift = max(0, layout.cursorCol - fieldWidth + 1)
            let visible = shift > 0 ? String(text.dropFirst(shift)) : text
            c.text(visible, x: x + labelWidth, y: row, maxWidth: fieldWidth)
            if on { cursor = (x + labelWidth + layout.cursorCol - shift, row) }
            row += 1
        }
        c.hline(x: x, y: row, width: width)
        row += 1
        // At the smallest window the header rows use the whole pane: prefix(-1) would trap.
        let bodyHeight = max(1, y + height - row)
        draft.body.scrollToCursor(width: width, height: bodyHeight)
        let layout = draft.body.layout(width: width)
        for (i, line) in layout.rows.dropFirst(draft.body.scroll).prefix(bodyHeight).enumerated() {
            c.text(line, x: x, y: row + i, maxWidth: width, style: line.hasPrefix(">") ? Self.dim : .plain)
        }
        if draft.field == .body {
            cursor = (x + layout.cursorCol, row + layout.cursorRow - draft.body.scroll)
        }
        composing = draft
    }

    // MARK: Status and help

    func drawStatus(_ c: inout Canvas, y: Int, width: Int) {
        switch mode {
        case .search(let q):
            c.text("/\(q)▏", x: 1, y: y, maxWidth: width - 2, style: Style(foreground: .cyan))
            c.text("Enter to browse results · Esc to clear · filters: from: is:unread has:attachment", x: max(24, TextWidth.of(q) + 6), y: y, maxWidth: width - TextWidth.of(q) - 8, style: Self.dim)
            return
        case .confirm(let prompt):
            c.text(prompt, x: 1, y: y, maxWidth: width - 2, style: Style(bold: true, foreground: .yellow))
            return
        default: break
        }
        let text: (String, Style)
        if let error = model.lastError {
            text = (error, Style(foreground: .red))
        } else if let notice {
            text = (notice, Self.accent)
        } else if composing != nil {
            text = ("Ctrl-S send · Esc close · Tab next field · plain text", Self.dim)
        } else if let offer = model.undoOffer {
            text = ("\(offer.label) · z to undo", Self.accent)
        } else if !model.status.isEmpty {
            text = (model.status, Self.dim)
        } else {
            text = ("j/k move · Tab panes · / search · e archive · # trash · r reply · c new · z undo · ? help · q quit", Self.dim)
        }
        c.text(text.0, x: 1, y: y, maxWidth: width - 2, style: text.1)
    }

    func drawHelp(_ c: inout Canvas, width: Int, height: Int) {
        let rows = [
            "Keys",
            "",
            "j k / ↓ ↑     next / previous (in the focused pane)",
            "Tab, h l      switch pane: mailboxes · list · reader",
            "Enter         open mailbox / read message",
            "Space b       page down / up in the reader (J K line by line)",
            "g G           first / last",
            "/             search (from: is:unread is:flagged has:attachment)",
            "1 2 3 0       Primary · Updates · Promos · all (inboxes)",
            "",
            "r a f         reply · reply all · forward",
            "c             new message (Ctrl-S send, Esc close)",
            "e # s u       archive · trash · flag · read/unread",
            "z             undo (also Undo Send, for 10 seconds)",
            "q             quit",
            "",
            "Any key to close.",
        ]
        let w = min(width - 4, 72), h = min(height - 2, rows.count + 2)
        let x0 = (width - w) / 2, y0 = (height - h) / 2
        c.fill(x: x0, y: y0, width: w, height: h, style: Style(reverse: false, background: .black))
        for (i, r) in rows.prefix(h - 2).enumerated() {
            c.text(r, x: x0 + 2, y: y0 + 1 + i, maxWidth: w - 4, style: i == 0 ? Style(bold: true, foreground: .cyan, background: .black) : Style(background: .black))
        }
    }
}
