import SpiderPrivacy
import SpiderStore
import SpiderSync
import SwiftUI

/// The right side: the open message in one pane, and a reply bar in its own pane below.
struct ReaderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var confirmUnsubscribe = false

    var body: some View {
        VStack(spacing: 10) {
            Group {
                if let message = model.selectedMessage {
                    VStack(spacing: 0) {
                        if !model.askTurns.isEmpty {
                            // A chat is in progress: one click closes the message and shows it again.
                            HStack {
                                Button { model.selection = [] } label: { Label("Back to chat", systemImage: "chevron.left").labelStyle(.titleAndIcon) }
                                    .buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 20).padding(.top, 12)
                        }
                        header(message).zIndex(1)  // its tooltips drop over the message below
                        Divider()
                        if let invite = model.invite {
                            InviteCard(invite: invite).padding(.horizontal, 16).padding(.top, 12)
                        }
                        if model.aiBusy != nil || model.aiCard != nil {
                            AICardView().padding(.horizontal, 16).padding(.top, 12)
                        }
                        if model.conversation.count > 1 {
                            if let body = model.body { privacyChips(body).padding(.horizontal, 16).padding(.top, 12) }
                            ConversationView()
                        } else if let body = model.body {
                            content(body, message: message)
                        } else {
                            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                } else if model.selection.count > 1 {
                    ContentUnavailableView("\(model.selection.count) messages selected", systemImage: "envelope.stack",
                                           description: Text("Archive, delete, flag or mark them all at once."))
                } else {
                    ChatPane()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .card()
            if let message = model.selectedMessage {
                ReplyBar(message: message).id(message.id).card()
            }
        }
        // On the reader itself, not on the "..." menu: attached to a menu it is presented only
        // while that menu is the one asking, so the Unsubscribe chip opened nothing.
        .confirmationDialog("Unsubscribe from this list?", isPresented: $confirmUnsubscribe) {
            if let method = model.unsubscribeMethod {
                Button(method.isWebPage ? "Open Unsubscribe Page" : "Unsubscribe") { model.unsubscribe() }
            }
        } message: {
            Text(model.unsubscribeMethod?.explanation ?? "")
        }
    }

    // MARK: Header

    @State private var showDetails = false

    /// Two rows. Who and when share the first with the tool strip (short text beside buttons);
    /// the subject has the second to itself, across the whole pane, and is never cut.
    func header(_ m: StoredMessage) -> some View {
        VStack(alignment: .leading, spacing: 11) {
        HStack(alignment: .center, spacing: 11) {
            Avatar(name: m.fromName, address: m.fromAddress, size: 36,
                   ring: model.accounts.count > 1 ? model.accountColor(m.accountID) : nil, logo: model.logo(for: m))
            // The sender block is a button: every address, the full date and what the receiving
            // server recorded about the sender.
            Button { showDetails.toggle() } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.fromName.isEmpty ? m.fromAddress : m.fromName)
                        .font(.system(size: 13.5, weight: .semibold))
                    HStack(spacing: 4) {
                        Text(metaLine(m))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Show details")
            .popover(isPresented: $showDetails, arrowEdge: .bottom) {
                MessageDetailsView(message: m, raw: model.body?.raw)
            }
            Spacer(minLength: 8)
            if model.selectedIsServerDraft {
                Button {
                    Task { if let id = await model.editSelectedDraft() { openWindow(id: "compose", value: id) } }
                } label: {
                    Label("Edit Draft", systemImage: "square.and.pencil")
                }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .help("Continue this draft here (⌥⌘E). Saving replaces the copy on the server.")
            }
            HStack(spacing: 2) {
                ToolButton(systemImage: "archivebox", help: "Archive (⌃⌘A)") { model.archive() }
                ToolButton(systemImage: "trash", help: model.inTrashOrJunk ? "Delete permanently" : "Move to Trash (⌘⌫)") { model.trash() }
                ToolButton(systemImage: m.flagged ? "flag.fill" : "flag", help: m.flagged ? "Unflag (⇧⌘L)" : "Flag (⇧⌘L)",
                           active: m.flagged) { model.toggleFlag() }
                ToolButton(systemImage: m.seen ? "envelope.badge" : "envelope.open",
                           help: m.seen ? "Mark as unread (⇧⌘U)" : "Mark as read (⇧⌘U)") { model.toggleRead() }
                Rectangle().fill(Theme.cardBorder).frame(width: 1, height: 16).padding(.horizontal, 3)
                SnoozeMenu()
                AIMenu()
                moreMenu
            }
            .padding(3)
            .fixedSize()
            .background(Theme.field, in: .rect(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.cardBorder, lineWidth: 0.5))
        }
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(m.subject.isEmpty ? "(no subject)" : m.subject)
                .font(.system(size: 19, weight: .semibold)).lineLimit(nil).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if m.flagged { Image(systemName: "flag.fill").font(.system(size: 12)).foregroundStyle(Theme.flag) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    var moreMenu: some View {
        Menu {
            Button("Reply") { compose(.reply) }
            Button("Reply All") { compose(.replyAll) }
            Button("Forward") { compose(.forward) }
            if let body = model.body, body.remoteBlocked > 0 {
                Divider()
                Button("Load Images") { model.loadRemoteContent() }
            }
            if model.unsubscribeMethod != nil {
                Divider()
                Button("Unsubscribe…") { confirmUnsubscribe = true }
            }
            if let m = model.selectedMessage, !model.isMine(m) {
                Divider()
                Button("No Reply Needed") { model.noReplyNeeded() }
                Menu("Move Sender to") {
                    ForEach(MailCategory.allCases, id: \.self) { category in
                        Button(category.title) { model.moveSenders(to: category) }.disabled(category == m.category)
                    }
                }
            }
        } label: {
            ToolIcon(systemImage: "ellipsis")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .tip("More actions", anchor: .trailing)
    }

    /// Remote images: hidden (load once, or always for this sender), or loaded for this sender
    /// (stop). Loading records the image hosts in the network ledger either way.
    @ViewBuilder
    func imagesChip(_ body: StoredBody) -> some View {
        let sender = model.selectedMessage?.fromAddress ?? ""
        if model.imageState == .loadedForSender {
            Menu {
                Button("Stop Loading Images from \(sender)") { model.stopImages(from: sender) }
            } label: {
                Chip(text: "Images on for this sender", systemImage: "photo.badge.checkmark")
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("This sender's verified mail loads remote images. Trackers are still removed.")
        } else if model.imageState == .loadedVerified {
            Chip(text: "Images on · verified sender", systemImage: "photo.badge.checkmark")
                .help("Your mail provider confirmed this message is from its sender, and Settings > Privacy loads images for such mail. Trackers are still removed.")
        } else if body.remoteBlocked > 0 {
            Menu {
                Button("Load Images") { model.loadRemoteContent() }
                Button("Always Load Images from \(sender)") { model.alwaysLoadImages() }
                if model.imageState == .senderNotVerified {
                    Divider()
                    Button("Stop Trusting \(sender)") { model.stopImages(from: sender) }
                }
            } label: {
                Chip(text: model.imageState == .senderNotVerified ? "Images hidden · sender not verified" : "Images hidden · Load",
                     systemImage: model.imageState == .senderNotVerified ? "exclamationmark.shield" : "photo")
            } primaryAction: {
                model.loadRemoteContent()
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help(model.imageState == .senderNotVerified
                  ? "You allow images from this sender, but your provider could not confirm this message is really from them, so they were not loaded. Click to load anyway."
                  : "Click to load remote images (⇧⌘I). Loading tells the sender you opened it.")
            Button("") { model.loadRemoteContent() }
                .keyboardShortcut("i", modifiers: [.command, .shift]).hidden().frame(width: 0)
        }
    }

    func compose(_ kind: ComposeFactory.Kind) {
        Task { if let id = await model.startCompose(kind) { openWindow(id: "compose", value: id) } }
    }

    // MARK: Content

    @ViewBuilder
    func content(_ body: StoredBody, message: StoredMessage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            privacyChips(body)
            Group {
                if let html = body.html {
                    // Designed mail keeps its own layout on a white sheet.
                    MessageWebView(html: html, allowRemote: body.remoteBlocked == 0, inlineImages: model.inlineImages)
                        .background(Color.white)
                } else {
                    // Plain text needs no frame: it reads as the page itself.
                    ScrollView {
                        Text(body.text ?? "")
                            .font(.system(size: 14.5 * Theme.messageScale))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .frame(maxWidth: 720, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6).padding(.vertical, 8)
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 14))
            .overlay { if body.html != nil { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.cardBorder, lineWidth: 1) } }
            if let id = message.id, let files = model.attachments[id], !files.isEmpty {
                AttachmentStrip(files: files)
            }
        }
        .padding(16)
    }

    func metaLine(_ m: StoredMessage) -> String {
        let when = m.date.map { d in
            Calendar.current.isDateInToday(d) ? "Today \(d.formatted(date: .omitted, time: .shortened))" : d.formatted(date: .abbreviated, time: .shortened)
        } ?? ""
        let to = model.accounts.count > 1 ? "to \(model.accountLabel(m.accountID))" : "to me"
        return [when, to].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    func privacyChips(_ body: StoredBody) -> some View {
        if body.trackersRemoved > 0 || body.remoteBlocked > 0 || model.imageState != .blocked || model.signInCode != nil
            || model.unsubscribeMethod != nil {
            HStack(spacing: 6) {
                if body.trackersRemoved > 0 {
                    Chip(text: "\(body.trackersRemoved) tracker\(body.trackersRemoved == 1 ? "" : "s") removed",
                         systemImage: "eye.slash", tint: Theme.accent)
                }
                if let code = model.signInCode {
                    Button { model.copySignInCode() } label: { Chip(text: "Copy code \(code)", systemImage: "doc.on.doc", tint: Theme.accent) }
                        .buttonStyle(.plain).help("Copy the sign-in code to the clipboard")
                }
                imagesChip(body)
                Spacer()
                // Under the header, not in it: the header row keeps its room for the subject.
                if model.unsubscribeMethod != nil {
                    Button { confirmUnsubscribe = true } label: { Chip(text: "Unsubscribe", systemImage: "hand.raised") }
                        .buttonStyle(.plain)
                        .tip("Stop this mailing list. You confirm first.", anchor: .trailing)
                }
            }
        }
    }
}

/// Reply without leaving the reader. Plain text, sent from the account that received the
/// message (switchable), through the normal queue with Undo Send. The attach and formatting
/// buttons hand over to the full compose window.
struct ReplyBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let message: StoredMessage
    @State private var text = ""
    @State private var fromAccount: String?
    @State private var sending = false
    @State private var suggestions: [String] = []
    @State private var suggesting = false
    @FocusState private var focused: Bool

    var from: String { fromAccount ?? message.accountID }
    var firstName: String {
        let name = message.fromName.isEmpty ? message.fromAddress : message.fromName
        return String(name.split(separator: " ").first ?? Substring(name))
    }

    /// A composer in two rows: the text on top, and under it the tools on the left (attach,
    /// formatting, reply suggestions) with the sending account and Send on the right.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !suggestions.isEmpty { suggestionChips }
            replyField
            toolRow
        }
        .contentShape(.rect)
        .onTapGesture { focused = true }
    }

    /// A text editor, not a text field: a field ends editing on Return, so a reply could never
    /// have a second line. Return adds a line here and ⌘Return sends. The hidden text sets the
    /// height (two lines at rest, up to four, then it scrolls) and the editor is laid over it:
    /// on its own an editor takes all the height it is offered. Longer replies belong in the full
    /// composer (the Aa button).
    var replyField: some View {
        Text(text.isEmpty || text.hasSuffix("\n") ? text + " " : text)
            .font(.system(size: 14))
            .lineLimit(2...4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 5)  // the editor's own inset on each side of a line
            .hidden()
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Reply to \(firstName)")
                        .font(.system(size: 14)).foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                TextEditor(text: $text)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused($focused)
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.command) else { return .ignored }
                        Task { await send() }
                        return .handled
                    }
            }
            .padding(.horizontal, 11).padding(.top, 14).padding(.bottom, 10)
    }

    /// Suggested replies, shown only after you ask for them. Clicking one fills the field.
    var suggestionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(suggestions, id: \.self) { s in
                    Button { text = s; suggestions = []; focused = true } label: {
                        Text(s).lineLimit(1).font(.system(size: 12.5))
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(Theme.selection, in: .rect(cornerRadius: 9))
                    }
                    .buttonStyle(.plain).help(s)
                }
                Button { suggestions = [] } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Hide suggestions")
            }
            .padding(.horizontal, 14)
        }
        .padding(.top, 12)
    }

    var toolRow: some View {
        HStack(spacing: 2) {
            ToolButton(systemImage: "paperclip", help: "Attach files (opens the full composer)", tipAbove: true, tipAnchor: .leading) { openFullComposer() }
            ToolButton(systemImage: "textformat", help: "Formatting (opens the full composer)", tipAbove: true, tipAnchor: .leading) { openFullComposer() }
            if model.aiEnabled {
                Button {
                    Task {
                        suggesting = true
                        suggestions = await model.suggestReplies()
                        suggesting = false
                    }
                } label: {
                    HStack(spacing: 5) {
                        if suggesting { ProgressView().controlSize(.mini) } else { Image(systemName: "sparkles") }
                        Text("Suggest")
                    }
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 9).frame(height: 28)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).disabled(suggesting)
                .tip("Three short replies to choose from. Nothing is sent until you press Send.", above: true, anchor: .leading)
            }
            Spacer(minLength: 8)
            Menu {
                ForEach(model.accounts) { account in
                    Button(account.email) { fromAccount = account.id }.disabled(!model.canSend(from: account.id))
                }
            } label: {
                HStack(spacing: 5) {
                    Circle().fill(model.accountColor(from)).frame(width: 7, height: 7)
                    Text(model.accounts.first { $0.id == from }?.email ?? from).font(.system(size: 12)).lineLimit(1)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).frame(height: 28)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.visible).fixedSize()
            .tip("Send from", above: true)
            Button { Task { await send() } } label: {
                HStack(spacing: 6) {
                    Text("Send").font(.system(size: 13, weight: .semibold))
                    Text("⌘↩").font(.system(size: 11)).opacity(0.7)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 30)
                .background(canSend ? Theme.accent : Theme.accent.opacity(0.35), in: .rect(cornerRadius: 10))
            }
            .buttonStyle(.plain).disabled(!canSend).tip("Send reply (⌘↩)", above: true, anchor: .trailing)
            .padding(.leading, 4)
        }
        .padding(.horizontal, 10).padding(.bottom, 10)
    }

    var canSend: Bool { !sending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.canSend(from: from) }

    func send() async {
        guard canSend else { return }
        sending = true
        defer { sending = false }
        if await model.quickReply(text, from: from) { text = "" }
    }

    /// Hands the reply (with whatever was typed) to the full compose window.
    func openFullComposer() {
        let typed = text
        Task {
            guard let id = await model.startCompose(.reply) else { return }
            if !typed.isEmpty, let draft = await model.loadDraft(id) {
                var m = draft.message
                m.text = typed + m.text
                await model.saveDraft(id, m)
            }
            text = ""
            openWindow(id: "compose", value: id)
        }
    }
}

/// A conversation as chat: other people on the left, you on the right, oldest at the top.
struct ConversationView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let senders = Set(model.conversation.filter { !model.isMine($0) }.map { $0.fromAddress.lowercased() })
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(model.conversation, id: \.id) { message in
                        Bubble(message: message,
                               stored: message.id.flatMap { model.conversationBodies[$0] },
                               mine: model.isMine(message),
                               showSender: senders.count > 1)
                            .id(message.id)
                    }
                }
                .padding(16)
            }
            .onAppear { proxy.scrollTo(model.conversation.last?.id, anchor: .bottom) }
            .onChange(of: model.conversation.last?.id) { _, id in proxy.scrollTo(id, anchor: .bottom) }
        }
    }
}

/// One message in a conversation. Text replies show only what that person wrote, with the
/// quoted history folded behind "···"; HTML-only messages are embedded as a card.
struct Bubble: View {
    @Environment(AppModel.self) private var model
    let message: StoredMessage
    let stored: StoredBody?
    let mine: Bool
    let showSender: Bool
    @State private var showQuoted = false
    @State private var htmlHeight: CGFloat = 220

    var body: some View {
        VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
            if showSender, !mine {
                Text(message.fromName.isEmpty ? message.fromAddress : message.fromName)
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            content
            if let id = message.id, let files = model.attachments[id], !files.isEmpty {
                AttachmentStrip(files: files, alignment: mine ? .trailing : .leading)
            }
            Text(meta)
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    @ViewBuilder
    var content: some View {
        if let body = stored {
            if let text = body.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                textBubble(QuotedText.split(text))
            } else if let html = body.html {
                MessageWebView(html: html, allowRemote: body.remoteBlocked == 0, inlineImages: InlineImages.extract(fromRaw: body.raw),
                               onContentHeight: { h in htmlHeight = min(max(h + 8, 80), 1400) })
                    .frame(height: htmlHeight)
                    .frame(maxWidth: 640)
                    .background(Color.white)
                    .clipShape(.rect(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.cardBorder, lineWidth: 1))
            } else {
                textBubble(.init(body: "(no text)", quoted: nil))
            }
        } else {
            ProgressView().controlSize(.small).padding(12)
        }
    }

    func textBubble(_ split: QuotedText.Split) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(split.body)
                .font(.system(size: 14 * Theme.messageScale))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let quoted = split.quoted {
                if showQuoted {
                    Text(quoted).font(.system(size: 12.5 * Theme.messageScale)).foregroundStyle(mine ? Color.white.opacity(0.8) : .secondary)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Button { withAnimation(.snappy) { showQuoted.toggle() } } label: {
                    Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(mine ? Color.white.opacity(0.2) : Theme.field, in: .capsule)
                }
                .buttonStyle(.plain)
                .help(showQuoted ? "Hide quoted text" : "Show quoted text")
            }
        }
        .foregroundStyle(mine ? Color.white : Color.primary)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(mine ? Theme.accent : Theme.card, in: .rect(cornerRadius: 16))
        .overlay { if !mine { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.cardBorder, lineWidth: 1) } }
        .frame(maxWidth: 560, alignment: mine ? .trailing : .leading)
    }

    var meta: String {
        let when = message.date.map { d in
            Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(date: .abbreviated, time: .shortened)
        } ?? ""
        let folder = message.mailbox.uppercased() == "INBOX" ? nil : message.mailbox
        return [when, mine ? "You" : nil, folder].compactMap { $0 }.joined(separator: " · ")
    }
}

/// The clock button: snooze presets, each showing when it ends.
struct SnoozeMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            ForEach(SnoozePreset.allCases, id: \.self) { preset in
                let date = preset.date()
                Button("\(preset.title) · \(SnoozeMenu.format(date))") { model.snooze(until: date, label: SnoozeMenu.format(date)) }
            }
        } label: {
            ToolIcon(systemImage: "clock")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .tip("Snooze", anchor: .trailing)
    }

    static func format(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

extension UnsubscribeMethod {
    var isWebPage: Bool { if case .webPage = self { true } else { false } }
}

/// A meeting invitation in the message: what, when, where, and your answer.
struct InviteCard: View {
    @Environment(AppModel.self) private var model
    let invite: CalendarInvite

    var when: String {
        guard let start = invite.start else { return "Time not given" }
        if invite.allDay { return start.formatted(date: .complete, time: .omitted) + " · all day" }
        var text = start.formatted(date: .complete, time: .shortened)
        if let end = invite.end { text += " to " + end.formatted(date: Calendar.current.isDate(start, inSameDayAs: end) ? .omitted : .abbreviated, time: .shortened) }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: invite.isCancelled ? "calendar.badge.minus" : "calendar").foregroundStyle(Theme.accent)
                Text(invite.isCancelled ? "Cancelled: \(invite.summary)" : invite.summary).font(.callout.weight(.semibold)).lineLimit(2)
            }
            Text(when).font(.system(size: 13))
            if let location = invite.location { Label(location, systemImage: "mappin.and.ellipse").font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            if let organizer = invite.organizer {
                Text("From \(organizer.name ?? organizer.address)\(invite.attendees.count > 1 ? " · \(invite.attendees.count) invited" : "")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if invite.isRequest, invite.organizer != nil {
                    if let answered = model.inviteAnswers[invite.uid] {
                        Label(answered.past, systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(CalendarInvite.Answer.allCases, id: \.self) { answer in
                            Button(answer.label) { model.answerInvite(answer) }
                                .disabled(!(model.selectedMessage.map { model.canSend(from: $0.accountID) } ?? false))
                        }
                    }
                }
                Spacer()
                Button("Open in Calendar") { model.openInviteInCalendar() }.buttonStyle(.link)
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(Theme.field, in: .rect(cornerRadius: 12))
    }
}

/// The reader's details popover: everything the header line has no room for.
struct MessageDetailsView: View {
    let message: StoredMessage
    /// The stored source; nil while the message is still downloading (then only what the list knows).
    let raw: Data?

    var body: some View {
        let details = raw.flatMap(MessageDetails.read(fromRaw:))
        let origin = raw.map(SenderVerification.origin(rawMessage:))
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 7) {
            row("from", people(details?.from) ?? sender)
            if let to = people(details?.to) { row("to", to) }
            if let cc = people(details?.cc) { row("cc", cc) }
            if let date = message.date { row("date", date.formatted(date: .complete, time: .shortened)) }
            row("subject", message.subject.isEmpty ? "(no subject)" : message.subject)
            if let mailedBy = origin?.mailedBy { row("mailed-by", mailedBy) }
            if let signedBy = origin?.signedBy { row("signed-by", signedBy) }
            if let origin, origin.mailedBy != nil || origin.signedBy != nil, let checker = origin.checkedBy {
                row("checked by", checker)
            }
        }
        .font(.system(size: 12.5))
        .padding(16)
        .frame(width: 420, alignment: .leading)
    }

    private var sender: String {
        message.fromName.isEmpty ? message.fromAddress : "\(message.fromName) <\(message.fromAddress)>"
    }

    private func people(_ list: [MailAddress]?) -> String? {
        guard let list, !list.isEmpty else { return nil }
        return list.map { a in a.name.map { "\($0) <\(a.address)>" } ?? a.address }.joined(separator: ", ")
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
