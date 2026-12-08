import SpiderStore
import SpiderSync
import SwiftUI

/// The right side: the open message, and a reply bar below a hairline.
struct ReaderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var confirmUnsubscribe = false

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let message = model.selectedMessage {
                    VStack(spacing: 0) {
                        header(message)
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
                    ContentUnavailableView("No message selected", systemImage: "envelope")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let message = model.selectedMessage {
                Hairline()
                ReplyBar(message: message).id(message.id)
            }
        }
    }

    // MARK: Header

    func header(_ m: StoredMessage) -> some View {
        HStack(spacing: 12) {
            Avatar(name: m.fromName, address: m.fromAddress, size: 38,
                   ring: model.accounts.count > 1 ? Theme.accountColor(model.accountIndex(m.accountID)) : nil)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.fromName.isEmpty ? m.fromAddress : m.fromName)
                        .font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        .help(m.fromAddress)
                    if m.flagged { Image(systemName: "flag.fill").font(.system(size: 11)).foregroundStyle(Theme.flag) }
                }
                Text(m.subject.isEmpty ? "(no subject)" : m.subject)
                    .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
            }
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                if model.selectedIsServerDraft {
                    Button {
                        Task { if let id = await model.editSelectedDraft() { openWindow(id: "compose", value: id) } }
                    } label: {
                        Label("Edit Draft", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .help("Continue this draft here (⌥⌘E). Saving replaces the copy on the server.")
                }
                IconButton(systemImage: "archivebox", help: "Archive (⌃⌘A)") { model.archive() }
                IconButton(systemImage: "trash", help: model.inTrashOrJunk ? "Delete permanently" : "Move to Trash (⌘⌫)") { model.trash() }
                IconButton(systemImage: m.flagged ? "flag.fill" : "flag", help: m.flagged ? "Unflag (⇧⌘L)" : "Flag (⇧⌘L)",
                                active: m.flagged) { model.toggleFlag() }
                SnoozeMenu()
                AIMenu()
                IconButton(systemImage: m.seen ? "envelope.badge" : "envelope.open",
                                help: m.seen ? "Mark as unread (⇧⌘U)" : "Mark as read (⇧⌘U)") { model.toggleRead() }
                moreMenu
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 22)  // the title bar is hidden: keep the header clear of the window's top edge
        .padding(.bottom, 10)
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
                        Button(category.rawValue.capitalized) { model.moveSenders(to: category) }.disabled(category == m.category)
                    }
                }
            }
        } label: {
            IconFace(systemImage: "ellipsis")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More")
        .confirmationDialog("Unsubscribe from this list?", isPresented: $confirmUnsubscribe) {
            if let method = model.unsubscribeMethod {
                Button(method.isWebPage ? "Open Unsubscribe Page" : "Unsubscribe") { model.unsubscribe() }
            }
        } message: {
            Text(model.unsubscribeMethod?.explanation ?? "")
        }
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
                    ScrollView {
                        Text(body.text ?? "")
                            .font(.system(size: 14))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                }
            }
            .clipShape(.rect(cornerRadius: Theme.rowRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.rowRadius).strokeBorder(Theme.cardBorder, lineWidth: 1))
            if let id = message.id, let files = model.attachments[id], !files.isEmpty {
                AttachmentStrip(files: files)
            }
            Text(metaLine(message))
                .font(.caption).foregroundStyle(.secondary)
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
        if body.trackersRemoved > 0 || body.remoteBlocked > 0 || model.imageState != .blocked || model.unsubscribeMethod != nil || model.signInCode != nil {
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
                if model.unsubscribeMethod != nil {
                    Button { confirmUnsubscribe = true } label: { Chip(text: "Unsubscribe", systemImage: "hand.raised") }
                        .buttonStyle(.plain)
                }
                Spacer()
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
    @FocusState private var focused: Bool

    var from: String { fromAccount ?? message.accountID }
    var firstName: String {
        let name = message.fromName.isEmpty ? message.fromAddress : message.fromName
        return String(name.split(separator: " ").first ?? Substring(name))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ReplySuggestions(text: $text)
            replyRow
        }
    }

    var replyRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Reply to \(firstName)", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1...6)
                .focused($focused)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Theme.field, in: .rect(cornerRadius: Theme.rowRadius))
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.command) else { return .ignored }
                    Task { await send() }
                    return .handled
                }
            Button { openFullComposer() } label: { Image(systemName: "paperclip") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Attach files (opens the full composer)")
            Button { openFullComposer() } label: { Text("Aa").font(.system(size: 13, weight: .semibold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Open in the full composer")
            Menu {
                ForEach(model.accounts) { account in
                    Button(account.email) { fromAccount = account.id }.disabled(!model.canSend(from: account.id))
                }
            } label: {
                HStack(spacing: 5) {
                    Circle().fill(Theme.accountColor(model.accountIndex(from))).frame(width: 8, height: 8)
                    Text(model.accounts.first { $0.id == from }?.email ?? from).font(.system(size: 12.5)).lineLimit(1)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(Theme.field, in: .rect(cornerRadius: Theme.rowRadius))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.visible).fixedSize()
            .help("Send from")
            Button { Task { await send() } } label: {
                HStack(spacing: 6) {
                    Text("Send").font(.system(size: 13, weight: .semibold))
                    Text("⌘↩").font(.system(size: 11)).opacity(0.75)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 30)
                .background(canSend ? Theme.accent : Theme.accent.opacity(0.35), in: .rect(cornerRadius: Theme.rowRadius))
            }
            .buttonStyle(.plain).disabled(!canSend).help("Send reply (⌘↩)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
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

/// A conversation as one thread: a line down the left with a node per message, oldest at the
/// top. Your own messages have a filled node; nothing is boxed or pushed to one side.
struct ConversationView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let last = model.conversation.last?.id
        let first = model.conversation.first?.id
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.conversation, id: \.id) { message in
                        ThreadEntry(message: message,
                                    stored: message.id.flatMap { model.conversationBodies[$0] },
                                    mine: model.isMine(message),
                                    isFirst: message.id == first, isLast: message.id == last)
                            .id(message.id)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 16)
            }
            .onAppear { proxy.scrollTo(last, anchor: .bottom) }
            .onChange(of: model.conversation.last?.id) { _, id in proxy.scrollTo(id, anchor: .bottom) }
        }
    }
}

/// One message on the thread line. Text replies show only what that person wrote, with the
/// quoted history folded behind "Show quoted text"; HTML-only messages are embedded as a sheet.
struct ThreadEntry: View {
    @Environment(AppModel.self) private var model
    let message: StoredMessage
    let stored: StoredBody?
    let mine: Bool
    let isFirst: Bool
    let isLast: Bool
    @State private var showQuoted = false
    @State private var htmlHeight: CGFloat = 220

    /// Where the node sits below the entry's top edge, level with the sender's name.
    private static let nodeTop: CGFloat = 3
    private static let nodeSize: CGFloat = 11

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(mine ? "You" : (message.fromName.isEmpty ? message.fromAddress : message.fromName))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(mine ? Theme.accent : Color.primary)
                    .lineLimit(1).help(message.fromAddress)
                Text(meta).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            content
            if let id = message.id, let files = model.attachments[id], !files.isEmpty {
                AttachmentStrip(files: files, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 28)
        .padding(.bottom, isLast ? 4 : 22)
        .overlay(alignment: .topLeading) { rail }
    }

    /// The thread line and this message's node. The line stops at the first and last nodes.
    var rail: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Rectangle().fill(isFirst ? Color.clear : Theme.cardBorder)
                    .frame(width: 1.5, height: Self.nodeTop + Self.nodeSize / 2)
                Rectangle().fill(isLast ? Color.clear : Theme.cardBorder)
                    .frame(width: 1.5).frame(maxHeight: .infinity)
            }
            Circle()
                .fill(mine ? Theme.accent : Theme.card)
                .overlay(Circle().strokeBorder(mine ? Theme.accent : Theme.secondaryText, lineWidth: 1.5))
                .frame(width: Self.nodeSize, height: Self.nodeSize)
                .padding(.top, Self.nodeTop)
        }
        .frame(width: Self.nodeSize)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    var content: some View {
        if let body = stored {
            if let text = body.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                textBlock(QuotedText.split(text))
            } else if let html = body.html {
                MessageWebView(html: html, allowRemote: body.remoteBlocked == 0, inlineImages: InlineImages.extract(fromRaw: body.raw),
                               onContentHeight: { h in htmlHeight = min(max(h + 8, 80), 1400) })
                    .frame(height: htmlHeight)
                    .frame(maxWidth: 680)
                    .background(Color.white)
                    .clipShape(.rect(cornerRadius: Theme.rowRadius))
                    .overlay(RoundedRectangle(cornerRadius: Theme.rowRadius).strokeBorder(Theme.cardBorder, lineWidth: 1))
            } else {
                textBlock(.init(body: "(no text)", quoted: nil))
            }
        } else {
            ProgressView().controlSize(.small).padding(.vertical, 8)
        }
    }

    func textBlock(_ split: QuotedText.Split) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(split.body)
                .font(.system(size: 14))
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let quoted = split.quoted {
                if showQuoted {
                    Text(quoted).font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) { Rectangle().fill(Theme.cardBorder).frame(width: 2) }
                }
                Button(showQuoted ? "Hide quoted text" : "Show quoted text") { withAnimation(.snappy) { showQuoted.toggle() } }
                    .buttonStyle(.link).font(.caption)
            }
        }
        .frame(maxWidth: 680, alignment: .leading)
    }

    var meta: String {
        let when = message.date.map { d in
            Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(date: .abbreviated, time: .shortened)
        } ?? ""
        let folder = message.mailbox.uppercased() == "INBOX" ? nil : message.mailbox
        return [when, folder].compactMap { $0 }.joined(separator: " · ")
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
            IconFace(systemImage: "clock")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Snooze")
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
