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
                        header(message)
                        Divider()
                        if let body = model.body {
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
            .card()
            if let message = model.selectedMessage {
                ReplyBar(message: message).id(message.id).card()
            }
        }
    }

    // MARK: Header

    func header(_ m: StoredMessage) -> some View {
        HStack(spacing: 12) {
            Avatar(name: m.fromName, address: m.fromAddress, size: 46,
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
            HStack(spacing: 8) {
                RoundIconButton(systemImage: "archivebox", help: "Archive (⌃⌘A)") { model.archive() }
                RoundIconButton(systemImage: "trash", help: model.inTrashOrJunk ? "Delete permanently" : "Move to Trash (⌘⌫)") { model.trash() }
                RoundIconButton(systemImage: m.flagged ? "flag.fill" : "flag", help: m.flagged ? "Unflag (⇧⌘L)" : "Flag (⇧⌘L)",
                                active: m.flagged) { model.toggleFlag() }
                RoundIconButton(systemImage: m.seen ? "envelope.badge" : "envelope.open",
                                help: m.seen ? "Mark as unread (⇧⌘U)" : "Mark as read (⇧⌘U)") { model.toggleRead() }
                moreMenu
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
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
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium))
                .frame(width: 34, height: 34)
                .background(Theme.card, in: .circle)
                .overlay(Circle().strokeBorder(Theme.cardBorder, lineWidth: 0.5))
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
            .clipShape(.rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.cardBorder, lineWidth: 1))
            HStack(spacing: 4) {
                Text(metaLine(message))
                if !body.attachmentNames.isEmpty {
                    Text("·")
                    Image(systemName: "paperclip")
                    Text(body.attachmentNames.replacingOccurrences(of: "\n", with: ", ")).lineLimit(1)
                }
            }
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
        if body.trackersRemoved > 0 || body.remoteBlocked > 0 || model.unsubscribeMethod != nil {
            HStack(spacing: 6) {
                if body.trackersRemoved > 0 {
                    Chip(text: "\(body.trackersRemoved) tracker\(body.trackersRemoved == 1 ? "" : "s") removed",
                         systemImage: "eye.slash", tint: Theme.accent)
                }
                if body.remoteBlocked > 0 {
                    Button { model.loadRemoteContent() } label: { Chip(text: "Images hidden · Load", systemImage: "photo") }
                        .buttonStyle(.plain).keyboardShortcut("i", modifiers: [.command, .shift]).help("Load remote images (⇧⌘I)")
                }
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
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Message \(firstName)", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1...6)
                .focused($focused)
                .padding(.vertical, 8)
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
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.field, in: .capsule)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.visible).fixedSize()
            .help("Send from")
            Text("⌘↩").font(.caption).foregroundStyle(.secondary)
            Button { Task { await send() } } label: {
                Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(canSend ? Theme.accent : Theme.accent.opacity(0.35), in: .circle)
            }
            .buttonStyle(.plain).disabled(!canSend).help("Send reply (⌘↩)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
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

extension UnsubscribeMethod {
    var isWebPage: Bool { if case .webPage = self { true } else { false } }
}
