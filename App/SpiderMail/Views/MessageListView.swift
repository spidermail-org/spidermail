import SpiderStore
import SpiderSync
import SwiftUI

/// The middle pane: header, search, and the message rows. Selection is handled here (not by
/// List) so rows can be styled freely: click, ⌘-click (toggle), ⇧-click (range), arrow keys
/// and j/k, ⇧+arrows to extend.
struct MessageListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @AppStorage("singleKeyShortcuts") private var singleKeyShortcuts = true
    @FocusState private var listFocused: Bool
    @State private var anchor: Int64?
    let sidebarCollapsed: Bool
    let expandSidebar: () -> Void

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            header
            searchField
            // The filters stay above the results, for narrowing without reopening the search window.
            if model.isSearching {
                SearchFilterRow(text: $model.searchText, suggestions: false).padding(.bottom, 10)
            }
            if model.showsTabs { tabs }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.messages, id: \.id) { message in
                            MessageRow(message: message,
                                       conversation: message.id.flatMap { model.conversationInfo[$0] },
                                       selected: message.id.map(model.selection.contains) ?? false,
                                       ringColor: model.accounts.count > 1 ? model.accountColor(message.accountID) : nil,
                                       tag: tag(for: message),
                                       onServer: message.id.map(model.foundOnServer.contains) ?? false,
                                       logo: model.logo(for: message),
                                       previewPending: model.previewPending(message))
                                .id(message.id)
                                .onAppear { model.rowAppeared(message) }
                                .contentShape(.rect)
                                .onTapGesture { click(message) }
                                .contextMenu { contextMenu(for: message) }
                        }
                        // The end of what is on this Mac: reaching it loads older mail.
                        if model.hasOlderMail, !model.messages.isEmpty || model.loadingOlder {
                            Group {
                                if model.loadingOlder {
                                    HStack(spacing: 8) {
                                        ProgressView().controlSize(.small)
                                        Text("Loading older mail…").foregroundStyle(.secondary)
                                    }
                                } else {
                                    Button("Load older mail") { model.loadOlder() }
                                        .buttonStyle(.plain).foregroundStyle(Theme.accent)
                                }
                            }
                            .font(.system(size: 12.5))
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .onAppear { model.loadOlder() }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($listFocused)
                .onKeyPress(phases: .down) { press in handleKey(press, proxy: proxy) }
            }
            .overlay {
                if model.listLoading {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(model.selectedFolder == nil ? "Connecting…" : "Loading mail…")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                } else if model.messages.isEmpty, model.isSearching {
                    ContentUnavailableView.search(text: model.searchText)
                } else if model.messages.isEmpty, model.selectedFolder != nil {
                    ContentUnavailableView("No Messages", systemImage: "tray")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let offer = model.undoOffer {
                    UndoBar(offer: offer).transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: model.undoOffer)
        }
        .background {
            // ⌘K focuses search from anywhere in the window.
            Button("") { model.showSearch = true }.keyboardShortcut("k", modifiers: .command).hidden()
        }
        // Back from the search window: arrow keys and j/k work in the list again.
        .onChange(of: model.showSearch) { _, open in if !open { listFocused = true } }
    }

    // MARK: Header and search

    var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if sidebarCollapsed {
                Button(action: expandSidebar) { Image(systemName: "sidebar.left") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Show sidebar")
                    .padding(.leading, 64)  // clear of the traffic lights
            }
            Text(model.isSearching ? "Search" : model.title(of: model.selectedFolder))
                .font(.system(size: 19, weight: .semibold)).lineLimit(1)
            Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.top, sidebarCollapsed ? 14 : 18)
        .padding(.bottom, 10)
    }

    var subtitle: String {
        if model.isSearching {
            let count = "\(model.messages.count) result\(model.messages.count == 1 ? "" : "s")"
            return model.serverSearchStatus.map { "\(count) · \($0)" } ?? count
        }
        if !model.status.isEmpty, model.status != "Error" { return model.status }
        let unread = model.messages.filter { !$0.seen }.count
        switch model.selectedFolder {
        case .allInboxes: return "\(model.accounts.count) account\(model.accounts.count == 1 ? "" : "s") · \(unread) unread"
        case .flagged: return "\(model.messages.count) flagged"
        case .toReply: return "\(model.messages.count) waiting on you"
        case .waiting: return "\(model.messages.count) without an answer"
        default: return unread > 0 ? "\(unread) unread" : ""
        }
    }

    // MARK: Search

    /// The search field is a button: searching happens in the search window (⌘K), and this
    /// shows the search the list is displaying, with a way to clear it.
    var searchField: some View {
        Button { model.showSearch = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text(model.isSearching ? model.searchText : "Search everything")
                    .foregroundStyle(model.isSearching ? Color.primary : Color.secondary).lineLimit(1)
                Spacer(minLength: 4)
                if model.isSearching {
                    Button { model.searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Clear search")
                } else {
                    Text("⌘K").font(.caption.monospaced()).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Theme.field, in: .rect(cornerRadius: 5))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.card, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.cardBorder, lineWidth: 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Search")
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }


    /// All and the inbox tabs, with unread conversation counts. Gmail accounts use Gmail's own
    /// tabs (Social and Forums appear when there is such mail); other accounts are sorted on this Mac.
    var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(model.shownTabs, id: \.self) { tab in
                    tabButton(tab, tab.title, model.tabCounts[tab] ?? 0)
                }
                // Every tab in one list, last: for looking across tabs, not the place to start.
                tabButton(nil, "All", model.tabCounts.values.reduce(0, +))
            }
            .padding(.horizontal, 14)
        }
        .padding(.bottom, 8)
    }

    func tabButton(_ tab: MailCategory?, _ title: String, _ count: Int) -> some View {
        let selected = model.inboxTab == tab
        return Button { model.inboxTab = tab } label: {
            HStack(spacing: 5) {
                Text(title).fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(selected ? Theme.accent : Color.primary.opacity(0.8))
                if count > 0 {
                    Text("\(count)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(selected ? Color.white : Theme.accent)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(selected ? Theme.accent : Theme.selection, in: .capsule)
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(selected ? Theme.selection : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(tab.map { "Show \($0.title) (Gmail accounts: Gmail's own tabs; others: sorted on this Mac from headers and sender)" } ?? "Show everything")
    }

    /// Where a row comes from, when the list mixes accounts or folders.
    func tag(for message: StoredMessage) -> (text: String, color: Color)? {
        let color = model.accountColor(message.accountID)
        if message.mailbox == AccountSyncer.snoozedFolderName, let id = message.messageID, let until = model.snoozedUntil[id] {
            return ("until \(SnoozeMenu.format(until))", Theme.flag)
        }
        let account = model.accountLabel(message.accountID)  // "Alice", "Northwind", or a display name
        if model.isSearching || model.selectedFolder == .flagged {
            return (model.accounts.count > 1 ? "\(account) · \(message.mailbox)" : message.mailbox, color)
        }
        if model.selectedFolder == .allInboxes, model.accounts.count > 1 { return (account, color) }
        return nil
    }

    // MARK: Selection

    func click(_ message: StoredMessage) {
        guard let id = message.id else { return }
        listFocused = true
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if model.selection.contains(id) { model.selection.remove(id) } else { model.selection.insert(id) }
            anchor = id
        } else if flags.contains(.shift), let anchor, let range = range(from: anchor, to: id) {
            model.selection = range
        } else {
            model.selection = [id]
            anchor = id
        }
    }

    func range(from a: Int64, to b: Int64) -> Set<Int64>? {
        let ids = model.messages.compactMap(\.id)
        guard let i = ids.firstIndex(of: a), let j = ids.firstIndex(of: b) else { return nil }
        return Set(ids[min(i, j)...max(i, j)])
    }

    func move(by offset: Int, extend: Bool, proxy: ScrollViewProxy) {
        let ids = model.messages.compactMap(\.id)
        guard !ids.isEmpty else { return }
        let current = (anchor.flatMap { model.selection.contains($0) ? $0 : nil } ?? model.selection.first).flatMap { ids.firstIndex(of: $0) }
        let cursor = extend ? (model.selection.compactMap { ids.firstIndex(of: $0) }.max { abs($0 - (current ?? 0)) < abs($1 - (current ?? 0)) } ?? current) : current
        let nextIndex = cursor.map { min(max($0 + offset, 0), ids.count - 1) } ?? 0
        let next = ids[nextIndex]
        if extend, let anchor, let range = range(from: anchor, to: next) {
            model.selection = range
        } else {
            model.selection = [next]
            anchor = next
        }
        proxy.scrollTo(next)
    }

    /// Arrow keys always; Gmail-style single keys when enabled. Only reaches here while the list
    /// has focus, so typing in a text field never triggers them.
    func handleKey(_ press: KeyPress, proxy: ScrollViewProxy) -> KeyPress.Result {
        let extend = press.modifiers.contains(.shift)
        switch press.key {
        case .downArrow: move(by: 1, extend: extend, proxy: proxy); return .handled
        case .upArrow: move(by: -1, extend: extend, proxy: proxy); return .handled
        case .delete, .deleteForward: model.trash(); return .handled
        default: break
        }
        guard singleKeyShortcuts, press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        switch press.characters {
        case "j": move(by: 1, extend: false, proxy: proxy)
        case "k": move(by: -1, extend: false, proxy: proxy)
        case "e": model.archive()
        case "#": model.trash()
        case "s": model.toggleFlag()
        case "I": if !model.selectedMessages.isEmpty { model.perform(.markRead(true)) }
        case "U": if !model.selectedMessages.isEmpty { model.perform(.markRead(false)) }
        case "r": compose(.reply)
        case "a": compose(.replyAll)
        case "f": compose(.forward)
        case "c": compose(nil)
        case "/": model.showSearch = true
        case "z": model.undo()
        default: return .ignored
        }
        return .handled
    }

    func compose(_ kind: ComposeFactory.Kind?) {
        if kind != nil, model.selectedMessage == nil { return }
        Task { if let id = await model.startCompose(kind) { openWindow(id: "compose", value: id) } }
    }

    @ViewBuilder
    func contextMenu(for message: StoredMessage) -> some View {
        // Right-clicking a row outside the selection acts on that row alone.
        let act: (() -> Void) -> Void = { action in
            if let id = message.id, !model.selection.contains(id) { model.selection = [id] }
            action()
        }
        Button("Reply") { act { compose(.reply) } }
        Button("Reply All") { act { compose(.replyAll) } }
        Button("Forward") { act { compose(.forward) } }
        Divider()
        Button("Archive") { act { model.archive() } }
        Button(model.inTrashOrJunk ? "Delete Permanently…" : "Move to Trash") { act { model.trash() } }
        Divider()
        Menu("Snooze") {
            ForEach(SnoozePreset.allCases, id: \.self) { preset in
                let date = preset.date()
                Button("\(preset.title) · \(SnoozeMenu.format(date))") { act { model.snooze(until: date, label: SnoozeMenu.format(date)) } }
            }
        }
        Button(message.flagged ? "Unflag" : "Flag") { act { model.toggleFlag() } }
        Button(message.seen ? "Mark as Unread" : "Mark as Read") { act { model.toggleRead() } }
        if model.selectedFolder == .waiting {
            Button("Stop Waiting") { act { model.noReplyNeeded() } }
        } else if model.selectedFolder == .toReply || message.category == .primary {
            Button("No Reply Needed") { act { model.noReplyNeeded() } }
        }
        Menu("Move to") {
            MoveTargets(act: act)
        }
        if !model.isMine(message) {
            Divider()
            Menu("Move Sender to") {
                ForEach(MailCategory.allCases, id: \.self) { category in
                    Button(category.title) { act { model.moveSenders(to: category) } }
                        .disabled(category == message.category)
                }
            }
        }
    }
}

struct MessageRow: View {
    let message: StoredMessage
    /// Set when the row stands for a whole conversation.
    var conversation: Conversation? = nil
    let selected: Bool
    var ringColor: Color?
    var tag: (text: String, color: Color)?
    /// Found by searching the server: the body is still there, it downloads when opened.
    var onServer = false
    /// The sender's verified brand logo, when the setting is on and one is known.
    var logo: NSImage?
    /// The preview text is still being downloaded: show a placeholder where it will be.
    var previewPending = false
    @State private var hovering = false

    var sender: String { message.fromName.isEmpty ? message.fromAddress : message.fromName }
    var unread: Bool { conversation?.hasUnread ?? !message.seen }
    var flagged: Bool { conversation?.isFlagged ?? message.flagged }

    var body: some View {
        let compact = Theme.compactList
        let scale = Theme.listScale
        let avatar: CGFloat = compact ? 26 : 40
        HStack(alignment: compact ? .center : .top, spacing: compact ? 10 : 12) {
            ZStack(alignment: .topLeading) {
                Avatar(name: message.fromName, address: message.fromAddress, size: avatar, ring: ringColor, logo: logo)
                if unread {
                    Circle().fill(Theme.accent).frame(width: 8, height: 8).offset(x: -12, y: avatar / 2 - 4)
                        .accessibilityLabel("Unread")
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(sender).font(.system(size: 14 * scale, weight: unread ? .semibold : .medium)).lineLimit(1)
                    if let count = conversation?.count, count > 1 {
                        Text("\(count)").font(.system(size: 12 * scale)).foregroundStyle(.secondary)
                            .accessibilityLabel("\(count) messages")
                    }
                    Spacer(minLength: 6)
                    Text(MailDate.short(message.date)).font(.system(size: 12 * scale))
                        .foregroundStyle(unread ? Theme.accent : Color.secondary)
                }
                HStack(spacing: 5) {
                    if flagged { Image(systemName: "flag.fill").font(.system(size: 10)).foregroundStyle(Theme.flag) }
                    Text(message.subject.isEmpty ? "(no subject)" : message.subject)
                        .font(.system(size: 13 * scale, weight: unread ? .medium : .regular)).lineLimit(1)
                    if message.hasAttachment == true || (compact && (tag != nil || onServer)) { Spacer(minLength: 4) }
                    if message.hasAttachment == true {
                        Image(systemName: "paperclip").font(.system(size: 10)).foregroundStyle(.secondary)
                            .accessibilityLabel("Has attachments")
                    }
                    // Compact has no preview line: where the row comes from moves up here.
                    if compact {
                        if onServer {
                            Image(systemName: "icloud").font(.system(size: 10)).foregroundStyle(Theme.accent)
                                .accessibilityLabel("On server")
                        }
                        if let tag { tagLabel(tag) }
                    }
                }
                // The preview line: its text, a placeholder bar while the text is on its way, and
                // no line at all when the message has no text (unless a tag needs the line).
                if !compact, !message.snippet.isEmpty || previewPending || tag != nil {
                    HStack(spacing: 6) {
                        if message.snippet.isEmpty, previewPending {
                            // Sized by an invisible line of text, so the row does not move when the text arrives.
                            Text(" ").font(.system(size: 12.5 * scale))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .leading) {
                                    GeometryReader { geo in
                                        Capsule().fill(Color.secondary.opacity(0.16))
                                            .frame(width: geo.size.width * 0.62, height: 7)
                                            .frame(maxHeight: .infinity, alignment: .center)
                                    }
                                }
                                .accessibilityLabel("Preview loading")
                        } else {
                            Text(message.snippet.isEmpty ? " " : message.snippet)
                                .font(.system(size: 12.5 * scale)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if let tag {
                            Spacer(minLength: 4)
                            tagLabel(tag)
                        }
                    }
                }
                if !compact {
                    if onServer || message.listUnsubscribe != nil {
                        HStack(spacing: 6) {
                            if onServer { Chip(text: "On server", systemImage: "icloud", tint: Theme.accent) }
                            if message.listUnsubscribe != nil { Chip(text: "Newsletter", systemImage: "newspaper") }
                        }
                        .padding(.top, 3)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, compact ? 6 : 10)
        .background(selected ? Theme.selection : (hovering ? Theme.hover : .clear), in: .rect(cornerRadius: Theme.rowRadius))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func tagLabel(_ tag: (text: String, color: Color)) -> some View {
        HStack(spacing: 4) {
            Circle().fill(tag.color).frame(width: 6, height: 6)
            Text(tag.text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .layoutPriority(1)
    }
}

struct UndoBar: View {
    @Environment(AppModel.self) private var model
    let offer: AppModel.UndoOffer

    var body: some View {
        HStack {
            Text(offer.label).lineLimit(1)
            Spacer()
            Button("Undo") {
                // ⌘Z while typing undoes the typing, not the mail action.
                if let typing = AppModel.typingTextView { typing.undoManager?.undo() } else { model.undo() }
            }
            .keyboardShortcut("z", modifiers: .command)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
        .padding(10)
        .task(id: offer.id) {
            // The bar stays exactly as long as the action can still be taken back.
            do { try await Task.sleep(for: .seconds(model.undoSeconds(for: offer))) } catch { return }
            model.dismissUndo(offer.id)
        }
    }
}

/// The folders the current selection can move to (one account's folders).
struct MoveTargets: View {
    @Environment(AppModel.self) private var model
    var act: (() -> Void) -> Void = { $0() }

    var body: some View {
        let targets = model.moveTargets
        if targets.isEmpty {
            Text("Select messages from one account")
        }
        ForEach(targets, id: \.name) { folder in
            Button(folder.name) { act { model.move(to: folder.name) } }
        }
    }
}
