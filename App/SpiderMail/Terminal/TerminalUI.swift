import AppKit
import SpiderPrivacy
import SpiderStore
import SpiderSync
import SpiderTUI

/// The terminal client: sidebar (mailboxes and accounts), message list, reader, status line.
/// It is another view over the same `AppModel` the window uses, so sync, actions, undo, search,
/// tabs and sending behave exactly as in the app.
@MainActor
final class TerminalUI {
    enum Focus { case sidebar, list, reader }
    enum Mode: Equatable {
        case normal
        case search(String)
        case confirm(String)
        case help
    }

    let model: AppModel
    var focus: Focus = .list
    var mode: Mode = .normal
    var sidebarIndex = 0
    var readerScroll = 0
    var listTop = 0
    var notice: String?
    /// The message being written, if any (it takes the reader pane).
    var composing: ComposeState?
    /// Where the text cursor goes in the last frame (only while writing).
    var cursor: (x: Int, y: Int)?
    var quitAsked = false

    init(model: AppModel) { self.model = model }

    // MARK: Sidebar

    struct SidebarItem {
        enum Kind { case header, folder(FolderRef), account(String) }
        var kind: Kind
        var title: String
        var count: Int
        var indent: Int
    }

    var sidebarItems: [SidebarItem] {
        var items: [SidebarItem] = [SidebarItem(kind: .header, title: "MAILBOXES", count: 0, indent: 0)]
        items.append(SidebarItem(kind: .folder(.allInboxes), title: "All inboxes", count: model.unread[.allInboxes] ?? 0, indent: 1))
        items.append(SidebarItem(kind: .folder(.flagged), title: "Flagged", count: 0, indent: 1))
        items.append(SidebarItem(kind: .folder(.toReply), title: "To Reply", count: model.unread[.toReply] ?? 0, indent: 1))
        if (model.unread[.waiting] ?? 0) > 0 { items.append(SidebarItem(kind: .folder(.waiting), title: "Waiting", count: model.unread[.waiting] ?? 0, indent: 1)) }
        items.append(SidebarItem(kind: .header, title: "", count: 0, indent: 0))
        items.append(SidebarItem(kind: .header, title: "ACCOUNTS", count: 0, indent: 0))
        for account in model.accounts {
            items.append(SidebarItem(kind: .account(account.id), title: model.accountLabel(account.id),
                                     count: model.inboxUnread(account.id), indent: 1))
            // Folders of the account in view (or the first one), like a disclosure.
            if model.selectedFolder?.accountID == account.id || (model.accounts.count == 1) {
                for folder in model.folders(of: account.id) where folder.role != "inbox" {
                    let ref = FolderRef.folder(account: account.id, name: folder.name)
                    items.append(SidebarItem(kind: .folder(ref), title: folder.name, count: model.unread[ref] ?? 0, indent: 2))
                }
            }
        }
        return items
    }

    func isSelectable(_ item: SidebarItem) -> Bool { if case .header = item.kind { false } else { true } }

    func isCurrent(_ item: SidebarItem) -> Bool {
        switch item.kind {
        case .header: false
        case .folder(let ref): model.selectedFolder == ref
        case .account(let id): model.selectedFolder == model.inboxRef(id)
        }
    }

    func moveSidebar(_ delta: Int) {
        let items = sidebarItems
        var i = sidebarIndex
        repeat { i += delta } while i >= 0 && i < items.count && !isSelectable(items[i])
        if i >= 0, i < items.count { sidebarIndex = i }
    }

    func openSidebarItem() {
        let items = sidebarItems
        guard sidebarIndex < items.count else { return }
        switch items[sidebarIndex].kind {
        case .header: return
        case .folder(let ref): model.selectedFolder = ref
        case .account(let id): if let inbox = model.inboxRef(id) { model.selectedFolder = inbox }
        }
        listTop = 0
        selectFirstIfNeeded()
    }

    // MARK: List

    var listIndex: Int? { model.selectedMessageID.flatMap { id in model.messages.firstIndex { $0.id == id } } }

    func selectFirstIfNeeded() {
        if listIndex == nil, let first = model.messages.first?.id { select(first) }
    }

    func moveList(_ delta: Int) {
        guard !model.messages.isEmpty else { return }
        let next = max(0, min(model.messages.count - 1, (listIndex ?? -1) + delta))
        if let id = model.messages[next].id { select(id) }
    }

    func select(_ id: Int64) {
        guard model.selectedMessageID != id else { return }
        model.selectedMessageID = id
        readerScroll = 0
    }

    // MARK: Keys

    /// Returns false when the client should quit.
    func handle(_ key: Key) -> Bool {
        if model.lastError != nil, mode == .normal { model.dismissError() }
        notice = nil
        switch mode {
        case .help:
            mode = .normal
            return true
        case .search(var query):
            switch key {
            case .escape: mode = .normal; model.searchText = ""
            case .enter: mode = .normal; focus = .list; selectFirstIfNeeded()
            case .backspace: query = String(query.dropLast()); mode = .search(query); model.searchText = query
            case .char(let c): query.append(c); mode = .search(query); model.searchText = query
            default: break
            }
            return true
        case .confirm:
            return handleConfirm(key)
        case .normal:
            break
        }
        if composing != nil { handleCompose(key); return true }

        switch key {
        case .char("q"), .ctrl("c"):
            if model.hasPendingSend, !quitAsked {
                quitAsked = true
                notice = "A message is waiting out its Undo Send window. Quit anyway? It is sent the next time Spider Mail runs. (q again to quit)"
                return true
            }
            return false
        case .char("?"): mode = .help
        case .tab: focus = focus == .sidebar ? .list : focus == .list ? .reader : .sidebar
        case .backTab: focus = focus == .reader ? .list : focus == .list ? .sidebar : .reader
        case .char("h"), .left: focus = focus == .reader ? .list : .sidebar
        case .char("l"), .right: focus = focus == .sidebar ? .list : .reader
        case .char("j"), .down: move(1)
        case .char("k"), .up: move(-1)
        case .char("J"): readerScroll += 1
        case .char("K"): readerScroll = max(0, readerScroll - 1)
        case .char(" "), .pageDown: readerScroll += 15
        case .char("b"), .pageUp: readerScroll = max(0, readerScroll - 15)
        case .char("g"), .home: if focus == .reader { readerScroll = 0 } else if let id = model.messages.first?.id { select(id) }
        case .char("G"), .end: if let id = model.messages.last?.id { select(id) }
        case .enter:
            if focus == .sidebar { openSidebarItem(); focus = .list } else if focus == .list { focus = .reader }
        case .escape:
            if model.isSearching { model.searchText = "" } else if focus == .reader { focus = .list }
        case .char("/"): mode = .search(model.searchText); focus = .list
        case .char("e"): model.archive(); afterRemoval()
        case .char("#"), .char("d"):
            model.trash()
            if model.confirmPermanentDelete {
                mode = .confirm("Delete \(model.selectedMessages.count == 1 ? "this message" : "\(model.selectedMessages.count) messages") permanently? It cannot be recovered. (y/n)")
            } else {
                afterRemoval()
            }
        case .char("s"): model.toggleFlag()
        case .char("u"): model.toggleRead()
        case .char("z"): model.undo()
        case .char("r"): compose(.reply)
        case .char("a"): compose(.replyAll)
        case .char("f"): compose(.forward)
        case .char("c"): compose(nil)
        case .char("i"): if model.body?.remoteBlocked ?? 0 > 0 { notice = "Images are not shown in the terminal; open the message in the app to load them." }
        case .char("0"): if model.showsTabs { model.inboxTab = nil; selectFirstIfNeeded() }
        case .char(let digit) where ("1"..."9").contains(digit):
            // 1, 2, 3... pick the tabs in the order they are drawn.
            if model.showsTabs, let n = digit.wholeNumberValue, n <= model.shownTabs.count {
                model.inboxTab = model.shownTabs[n - 1]; selectFirstIfNeeded()
            }
        default: break
        }
        quitAsked = false
        return true
    }

    func move(_ delta: Int) {
        switch focus {
        case .sidebar: moveSidebar(delta)
        case .list: moveList(delta)
        case .reader: readerScroll = max(0, readerScroll + delta)
        }
    }

    /// After a message leaves the list, keep a message selected so the next key acts on something.
    func afterRemoval() {
        readerScroll = 0
        selectFirstIfNeeded()
    }

    func handleConfirm(_ key: Key) -> Bool {
        if let draft = composing {
            switch key {
            case .char("y") where !draft.closing:
                let message = draft.build()
                composing = nil
                mode = .normal
                Task {
                    if await model.sendComposed(message, accountID: draft.accountID) { notice = "Sending in 10 seconds · z to undo" }
                }
            case .char("d"):
                let message = draft.build()
                composing = nil
                mode = .normal
                Task { await model.saveComposedDraft(message, accountID: draft.accountID) }
            case .char("n"):
                composing = nil
                mode = .normal
                notice = "Discarded"
            case .char("e"), .escape:
                composing?.closing = false
                mode = .normal
            default: break
            }
            return true
        }
        // Permanent delete.
        if key == .char("y") { model.deletePermanentlyConfirmed(); afterRemoval() }
        model.confirmPermanentDelete = false
        mode = .normal
        return true
    }

    // MARK: Compose (built-in editor; a sandboxed app cannot run a terminal editor)

    func compose(_ kind: ComposeFactory.Kind?) {
        if kind != nil, model.selectedMessage == nil { notice = "Select a message first"; return }
        Task {
            guard let (message, accountID) = await model.composeForTerminal(kind) else { return }
            let title = switch kind { case .reply: "Reply"; case .replyAll: "Reply all"; case .forward: "Forward"; case nil: "New message" }
            composing = ComposeState(message: message, accountID: accountID, title: title,
                                     from: model.accounts.first { $0.id == accountID }?.email ?? "")
            focus = .reader
            TerminalApp.redraw()
        }
    }

    func handleCompose(_ key: Key) {
        guard var draft = composing else { return }
        switch key {
        case .ctrl("s"), .ctrl("x"):
            let m = draft.build()
            if m.to.isEmpty && m.cc.isEmpty && m.bcc.isEmpty {
                notice = "Add a recipient first (To)"
                draft.field = .to
            } else {
                let to = MailAddress.formatList(m.to + m.cc + m.bcc)
                mode = .confirm("Send \"\(m.subject.isEmpty ? "(no subject)" : m.subject)\" to \(to)?  y send · e keep writing · d save as draft · n discard")
            }
        case .escape:
            draft.closing = true
            mode = .confirm("Close this message?  d save as draft · n discard · e keep writing")
        case .tab: draft.field = draft.field.next
        case .backTab: draft.field = draft.field.previous
        default:
            if draft.field == .body {
                switch key {
                case .char(let c): draft.body.insert(c)
                case .enter: draft.body.newline()
                case .backspace: draft.body.backspace()
                case .delete: draft.body.deleteForward()
                case .left: draft.body.left()
                case .right: draft.body.right()
                case .up: draft.body.up()
                case .down: draft.body.down()
                case .home, .ctrl("a"): draft.body.home()
                case .end, .ctrl("e"): draft.body.end()
                case .ctrl("u"): draft.body.deleteToLineStart()
                case .pageUp: for _ in 0..<10 { draft.body.up() }
                case .pageDown: for _ in 0..<10 { draft.body.down() }
                default: break
                }
            } else {
                switch key {
                case .char(let c): draft.headers[draft.field, default: TextEditorState()].insert(c)
                case .enter: draft.field = draft.field.next
                case .backspace: draft.headers[draft.field, default: TextEditorState()].backspace()
                case .left: draft.headers[draft.field, default: TextEditorState()].left()
                case .right: draft.headers[draft.field, default: TextEditorState()].right()
                case .home, .ctrl("a"): draft.headers[draft.field, default: TextEditorState()].home()
                case .end, .ctrl("e"): draft.headers[draft.field, default: TextEditorState()].end()
                case .ctrl("u"): draft.headers[draft.field, default: TextEditorState()].deleteToLineStart()
                case .down: draft.field = draft.field.next
                case .up: draft.field = draft.field.previous
                default: break
                }
            }
        }
        composing = draft
    }
}

/// A message being written in the terminal.
struct ComposeState {
    enum Field: CaseIterable {
        case to, cc, bcc, subject, body
        var next: Field { let all = Field.allCases; return all[(all.firstIndex(of: self)! + 1) % all.count] }
        var previous: Field { let all = Field.allCases; return all[(all.firstIndex(of: self)! + all.count - 1) % all.count] }
        var label: String { switch self { case .to: "To"; case .cc: "Cc"; case .bcc: "Bcc"; case .subject: "Subject"; case .body: "" } }
    }

    var message: OutgoingMessage
    let accountID: String
    let title: String
    let from: String
    var field: Field
    var headers: [Field: TextEditorState]
    var body: TextEditorState
    /// The "close?" question is open (Esc), as opposed to "send?".
    var closing = false

    init(message: OutgoingMessage, accountID: String, title: String, from: String) {
        self.message = message; self.accountID = accountID; self.title = title; self.from = from
        func line(_ s: String) -> TextEditorState { var e = TextEditorState(s); e.end(); return e }
        headers = [.to: line(MailAddress.formatList(message.to)), .cc: line(MailAddress.formatList(message.cc)),
                   .bcc: line(MailAddress.formatList(message.bcc)), .subject: line(message.subject)]
        body = TextEditorState(message.text)   // cursor at the top, above the signature and quote
        field = message.to.isEmpty ? .to : .body
    }

    func build() -> OutgoingMessage {
        var m = message
        m.to = MailAddress.parseList(headers[.to]?.text ?? "")
        m.cc = MailAddress.parseList(headers[.cc]?.text ?? "")
        m.bcc = MailAddress.parseList(headers[.bcc]?.text ?? "")
        m.subject = headers[.subject]?.text ?? ""
        m.text = body.text
        m.rich = nil  // the terminal writes plain text
        return m
    }
}
