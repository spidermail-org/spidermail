import AppKit
import SpiderAI
import SpiderStore
import SwiftUI

/// Chat with your mail, in the reader pane while no message is open. The start page has the
/// question box, a few ready questions and who is waiting on you; a question turns the pane into
/// the conversation. Every sentence here is a claim about the app: keep it true.
struct ChatPane: View {
    @Environment(AppModel.self) private var model
    /// Design snapshots only (Debug): fixed rows, AI shown as on, and no scroll view, which an
    /// offscreen render leaves blank.
    var preview: [StoredMessage]?
    @State private var showHome = true
    @State private var waiting: [StoredMessage] = []
    private var aiOn: Bool { preview != nil || model.aiEnabled }
    private var waitingRows: [StoredMessage] { preview ?? waiting }

    var body: some View {
        Group {
            if preview != nil {
                homeContent
            } else if showHome || model.askTurns.isEmpty {
                ScrollView { homeContent }
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Button { showHome = true } label: { Label("Back", systemImage: "chevron.left").labelStyle(.titleAndIcon) }
                        Spacer()
                        Button("Start over") { model.clearAsk(); showHome = true }
                    }
                    .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(.secondary)
                    .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 6)
                    ChatTranscript()
                    ChatInput(placeholder: "Ask more, or say what to do with these…").padding(.horizontal, 20).padding(.top, 8)
                    ChatFootnote().padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 14)
                }
            }
        }
        .onAppear { showHome = model.askTurns.isEmpty; waiting = model.waitingOnYou() }
        .onChange(of: model.unread[.toReply]) { _, _ in waiting = model.waitingOnYou() }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let word = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        return model.greetingName.map { "\(word), \($0)" } ?? word
    }

    /// Ready questions, each one something the chat can really answer from this Mac.
    private var suggestions: [String] {
        var out = ["What's waiting on me today?"]
        if let n = model.unread[.allInboxes], n > 0 { out.append("Show my unread") }
        if let n = model.unread[.flagged], n > 0 { out.append("Go through my flagged mail") }
        out.append("Who hasn't answered me?")
        return out
    }

    private var homeContent: some View {
        VStack(alignment: .leading, spacing: 0) {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Text(greeting).font(.system(size: 26, weight: .bold)).padding(.top, 2)
                Text("What would you like to find?").font(.system(size: 13.5)).foregroundStyle(.secondary).padding(.top, 2)

                if aiOn {
                    ChatInput(placeholder: "What's waiting on me today?", tall: true, startsOver: true) { showHome = false }
                        .padding(.top, 18)
                    FlowRow(spacing: 8) {
                        ForEach(suggestions, id: \.self) { text in
                            Button { model.clearAsk(); model.ask(text, accountID: nil); showHome = false } label: {
                                Text(text).font(.system(size: 12.5)).padding(.horizontal, 11).padding(.vertical, 6)
                                    .background(Theme.field, in: .capsule)
                                    .overlay(Capsule().strokeBorder(Theme.cardBorder, lineWidth: 0.5))
                            }
                            .buttonStyle(.plain).disabled(model.askBusy)
                        }
                    }
                    .padding(.top, 12)
                    HStack {
                        ChatFootnote(previewOn: preview != nil)
                        if !model.askTurns.isEmpty {
                            Button("Continue the last chat") { showHome = false }.buttonStyle(.link).font(.caption)
                        }
                    }
                    .padding(.top, 12)
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ask about your mail").font(.system(size: 13.5, weight: .medium))
                            Text("AI is off. Choose where questions are answered: on this Mac, or with a provider of your choice.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        SettingsLink { Text("Open Settings") }
                    }
                    .padding(14)
                    .background(Theme.field, in: .rect(cornerRadius: 14))
                    .padding(.top, 18)
                }

                if !waitingRows.isEmpty {
                    Text("WAITING ON YOU").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.top, 26).padding(.bottom, 6)
                    ForEach(waitingRows, id: \.id) { m in
                        Button { model.selectedFolder = .toReply; model.selectedMessageID = m.id } label: {
                            HStack(spacing: 10) {
                                Avatar(name: m.fromName, address: m.fromAddress, size: 30)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Reply to \(m.fromName.isEmpty ? m.fromAddress : m.fromName)").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    Text(m.subject.isEmpty ? "(no subject)" : m.subject).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 11)).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 5).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        .padding(.horizontal, 28).padding(.top, 44).padding(.bottom, 20)
        .frame(maxWidth: 620, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Where the text goes, in one line, under every chat box.
struct ChatFootnote: View {
    @Environment(AppModel.self) private var model
    var previewOn = false
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "sparkles").foregroundStyle(Theme.accent)
            Text(previewOn || model.aiEnabled
                 ? "Answered by \(previewOn ? "Apple Intelligence (on this Mac)" : model.aiConfig.kind.label), from the mail this Mac finds for your question. No email is sent, moved or deleted unless you press a button."
                 : "AI is off.")
            Spacer(minLength: 0)
        }
        .font(.caption).foregroundStyle(.secondary)
    }
}

/// The question box. Return sends; Shift-Return makes a new line.
struct ChatInput: View {
    @Environment(AppModel.self) private var model
    var placeholder: String
    var tall = false
    /// On the start page a question begins a new conversation.
    var startsOver = false
    var accountID: String?
    var sent: () -> Void = {}
    @State private var question = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $question, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(tall ? 2...5 : 1...4).focused($focused)
                .onSubmit(send)
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26).background(canSend ? Theme.accent : Theme.accent.opacity(0.3), in: .circle)
            }
            .buttonStyle(.plain).disabled(!canSend).accessibilityLabel("Ask")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.card, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(focused ? Theme.accent : Theme.cardBorder, lineWidth: focused ? 1.5 : 1))
        .contentShape(.rect)
        .onTapGesture { focused = true }
    }

    var canSend: Bool { model.aiEnabled && !model.askBusy && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func send() {
        guard canSend else { return }
        if startsOver { model.clearAsk() }
        model.ask(question, accountID: accountID)
        question = ""
        sent()
    }
}

/// The turns of the chat: question, what the app looked at, answer, the messages it cites.
struct ChatTranscript: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(model.askTurns) { turn in ChatTurnView(turn: turn).id(turn.id) }
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.askTurns) { _, turns in
                if let last = turns.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
    }
}

struct ChatTurnView: View {
    @Environment(AppModel.self) private var model
    let turn: AppModel.AskTurn

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(Theme.accent)
                Text(turn.question).font(.system(size: 14, weight: .medium)).textSelection(.enabled)
            }
            ForEach(turn.steps) { step in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).frame(width: 14)
                    Text(step.label)
                    Text(step.detail).foregroundStyle(.tertiary)
                }
                .font(.system(size: 13)).foregroundStyle(.secondary)
            }
            if let working = turn.working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini).frame(width: 14)
                    Text(working).font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            if let error = turn.error {
                Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
            if let answer = turn.answer {
                Text(answer).font(.system(size: 14.5)).lineSpacing(3).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
            }
            if let proposal = turn.proposal { proposalHeader(proposal) }
            if !turn.sources.isEmpty { sourceList }
            if let proposal = turn.proposal, proposal.state == .pending {
                HStack(spacing: 8) {
                    Button { model.applyProposal(turn.id) } label: {
                        Text(Self.verb(proposal.action)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 6).background(Theme.accent, in: .capsule)
                    }
                    Button { model.cancelProposal(turn.id) } label: {
                        Text("Cancel").font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 6).background(Theme.field, in: .capsule)
                    }
                }
                .buttonStyle(.plain)
            }
            if turn.sent > 0, let answer = turn.answer {
                HStack(spacing: 4) {
                    Image(systemName: turn.onDevice ? "lock.laptopcomputer" : "arrow.up.forward.app")
                    Text(turn.onDevice ? "Answered on this Mac from \(turn.sent) message\(turn.sent == 1 ? "" : "s")"
                                       : "\(turn.sent) message\(turn.sent == 1 ? "" : "s") sent to \(turn.destination), recorded in Network Activity")
                    if turn.truncated { Text("· some mail was left out or shortened") }
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(answer, forType: .string)
                    }
                    .buttonStyle(.link)
                }
                .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    static func verb(_ action: ChatPlan.Action) -> String {
        switch action {
        case .archive: "Archive"
        case .trash: "Move to Trash"
        case .markRead: "Mark as Read"
        case .markUnread: "Mark as Unread"
        case .flag: "Flag"
        case .unflag: "Remove Flag"
        }
    }

    @ViewBuilder func proposalHeader(_ proposal: AppModel.AskTurn.Proposal) -> some View {
        let n = turn.sources.count
        let what = n == 1 ? "this message" : "these \(n) messages"
        switch proposal.state {
        case .pending:
            Text("\(Self.verb(proposal.action)) \(what)? Nothing changes until you press the button, and you can undo it afterwards.")
                .font(.system(size: 14.5)).lineSpacing(3)
        case .done:
            Label("Done: \(Self.verb(proposal.action).lowercased()), \(n) message\(n == 1 ? "" : "s").", systemImage: "checkmark.circle.fill")
                .font(.system(size: 13.5)).foregroundStyle(.secondary)
        case .cancelled:
            Text("Cancelled. Nothing was changed.").font(.system(size: 13.5)).foregroundStyle(.secondary)
        }
    }

    /// The messages as one bordered list; a row opens the message in the main window.
    var sourceList: some View {
        VStack(spacing: 0) {
            ForEach(Array(turn.sources.enumerated()), id: \.offset) { index, m in
                if index > 0 { Divider() }
                Button { open(m) } label: {
                    HStack(spacing: 10) {
                        Avatar(name: m.fromName, address: m.fromAddress, size: 32,
                               ring: model.accounts.count > 1 ? model.accountColor(m.accountID) : nil)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.fromName.isEmpty ? m.fromAddress : m.fromName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text(m.subject.isEmpty ? "(no subject)" : m.subject).font(.system(size: 12.5)).lineLimit(1)
                        }
                        Spacer()
                        Text(MailDate.short(m.date)).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Theme.card, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.cardBorder, lineWidth: 1))
    }

    func open(_ message: StoredMessage) {
        model.openFromChat(message)
        // From the Ask AI window: bring the main window forward so the message is visible.
        if NSApp.keyWindow?.title == "Ask AI" { NSApp.windows.first { $0.canBecomeMain && $0.title != "Ask AI" }?.makeKeyAndOrderFront(nil) }
    }
}

/// Ask AI in its own window (⌥⌘A): the same chat, for asking while a message is open.
struct AskAIView: View {
    @Environment(AppModel.self) private var model
    @State private var account: String?   // nil = all accounts

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ask AI").font(.title3.weight(.semibold))
                    Text(model.aiEnabled ? model.aiConfig.kind.label : "AI is off").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.clearAsk() } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.plain).help("New conversation").disabled(model.askTurns.isEmpty)
            }
            .padding(14)
            Divider()
            if !model.aiEnabled {
                ContentUnavailableView {
                    Label("AI is off", systemImage: "sparkles")
                } description: {
                    Text("Choose where questions are answered: on this Mac, or with a provider of your choice.")
                } actions: {
                    SettingsLink { Text("Open Settings") }
                }
            } else if model.askTurns.isEmpty {
                ContentUnavailableView("Ask about your mail", systemImage: "sparkles",
                                       description: Text("For example: What's waiting on me today? How much was the last Northwind invoice?\nThe mail is found on this Mac; only those messages are given to the AI."))
            } else {
                ChatTranscript()
            }
            VStack(alignment: .leading, spacing: 8) {
                ChatInput(placeholder: "Ask about your mail…", accountID: account)
                HStack {
                    if model.accounts.count > 1 {
                        Picker("", selection: $account) {
                            Text("All Accounts").tag(String?.none)
                            ForEach(model.accounts) { Text($0.email).tag(String?.some($0.id)) }
                        }
                        .labelsHidden().fixedSize()
                    }
                    Spacer()
                    Text("AI can be wrong. Open the listed messages to check.").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .padding(12)
        }
        .frame(minWidth: 480, minHeight: 420)
    }
}
