import AppKit
import SpiderAI
import SpiderStore
import SwiftUI

/// The AI menu in the reader header. With AI off it only offers the way to Settings.
struct AIMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Menu {
            if model.aiEnabled {
                Button("Ask AI About My Mail…") { openWindow(id: "ask") }
                Divider()
                Button("Summarize Conversation") { model.summarizeConversation() }
                Button("Translate to \(AppModel.systemLanguageName)") { model.translateSelected() }
            } else {
                Text("AI is off")
                SettingsLink { Text("Set Up AI…") }
            }
        } label: {
            Image(systemName: "sparkles").font(.system(size: 13, weight: .medium))
                .frame(width: 34, height: 34)
                .background(Theme.card, in: .circle)
                .overlay(Circle().strokeBorder(Theme.cardBorder, lineWidth: 0.5))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(model.aiEnabled ? "AI: summarize or translate (\(model.aiConfig.kind.label))" : "AI is off. Choose a provider in Settings.")
    }
}

/// Summary or translation at the top of the reader, labelled with where the text went.
struct AICardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let busy = model.aiBusy {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(busy).font(.callout).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(12)
            .background(Theme.field, in: .rect(cornerRadius: 12))
        } else if let card = model.aiCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                    Text(title(card)).font(.callout.weight(.semibold))
                    Spacer()
                    Button { model.dismissAICard() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Close")
                }
                Text(card.text).font(.system(size: 13.5)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Image(systemName: card.onDevice ? "lock.laptopcomputer" : "arrow.up.forward.app")
                    Text(card.onDevice ? "Made on this Mac" : "Text sent to \(card.destination), recorded in Network Activity")
                    if card.truncated { Text("· long mail was shortened to fit") }
                }
                .font(.caption).foregroundStyle(.secondary)
                Text("AI can be wrong. Check details against the message.").font(.caption2).foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Theme.selection.opacity(0.45), in: .rect(cornerRadius: 12))
        }
    }

    func title(_ card: AppModel.AICard) -> String {
        switch card.kind {
        case .summary: "Summary"
        case .translation(let language): "Translation (\(language))"
        }
    }
}

/// Rewrite menu for the compose window: acts on the selection, or the whole text when nothing is
/// selected. Quoted lines (">") are left as they are.
struct AIRewriteMenu: View {
    @Environment(AppModel.self) private var model
    @ObservedObject var controller: RichTextController
    @State private var working = false

    var body: some View {
        Menu {
            ForEach(MailAI.Style.allCases, id: \.self) { style in
                Button(style.label) { Task { await rewrite(style) } }
            }
        } label: {
            if working { ProgressView().controlSize(.small) } else { Image(systemName: "sparkles") }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(working || !model.aiEnabled)
        .help(model.aiEnabled ? "Rewrite with AI (\(model.aiConfig.kind.label))" : "AI is off. Choose a provider in Settings.")
    }

    private func rewrite(_ style: MailAI.Style) async {
        guard let (range, text) = controller.rewriteTarget(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        working = true
        defer { working = false }
        if let new = await model.rewrite(text, style: style) { controller.replace(range, with: new) }
    }
}

/// Reply suggestions for the reply bar.
struct ReplySuggestions: View {
    @Environment(AppModel.self) private var model
    @Binding var text: String
    @State private var suggestions: [String] = []
    @State private var loading = false

    var body: some View {
        if model.aiEnabled {
            HStack(spacing: 6) {
                Button {
                    Task {
                        loading = true
                        suggestions = await model.suggestReplies()
                        loading = false
                    }
                } label: {
                    if loading { ProgressView().controlSize(.mini) } else { Label("Suggest replies", systemImage: "sparkles") }
                }
                .buttonStyle(.plain).font(.caption).foregroundStyle(Theme.accent).disabled(loading)
                .help("Three short replies to choose from. Nothing is sent until you press Send.")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(suggestions, id: \.self) { s in
                            Button { text = s; suggestions = [] } label: {
                                Text(s).lineLimit(1).font(.caption)
                                    .padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(Theme.field, in: .capsule)
                            }
                            .buttonStyle(.plain).help(s)
                        }
                    }
                }
            }
        }
    }
}

/// Ask AI: questions about your mail, answered from messages found on this Mac, with the
/// messages it used listed under each answer.
struct AskAIView: View {
    @Environment(AppModel.self) private var model
    @State private var question = ""
    @State private var account: String?   // nil = all accounts
    @FocusState private var focused: Bool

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
                                       description: Text("For example: When is dinner with Sam? How much was the last Northwind invoice?\nThe matching messages are found on this Mac; only those are given to the AI."))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(model.askTurns) { turn in AskTurnView(turn: turn).id(turn.id) }
                            if model.askBusy { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking through your mail…").font(.callout).foregroundStyle(.secondary) } }
                        }
                        .padding(16)
                    }
                    .onChange(of: model.askTurns) { _, turns in
                        if let last = turns.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Ask about your mail…", text: $question, axis: .vertical)
                        .textFieldStyle(.plain).lineLimit(1...4).focused($focused)
                        .onSubmit(send)
                    Button(action: send) {
                        Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 28, height: 28).background(canSend ? Theme.accent : Theme.accent.opacity(0.35), in: .circle)
                    }
                    .buttonStyle(.plain).disabled(!canSend)
                }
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
        .onAppear { focused = true }
    }

    var canSend: Bool { model.aiEnabled && !model.askBusy && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func send() {
        guard canSend else { return }
        model.ask(question, accountID: account)
        question = ""
    }
}

private struct AskTurnView: View {
    @Environment(AppModel.self) private var model
    let turn: AppModel.AskTurn

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer(minLength: 60)
                Text(turn.question).font(.system(size: 13.5)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Theme.accent, in: .rect(cornerRadius: 16))
            }
            if let error = turn.error {
                Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            } else if let answer = turn.answer {
                Text(answer).font(.system(size: 13.5)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Array(turn.sources.enumerated()), id: \.offset) { index, source in
                    Button { open(source) } label: {
                        HStack(spacing: 8) {
                            Text("\(index + 1)").font(.caption.weight(.semibold)).foregroundStyle(.white)
                                .frame(width: 18, height: 18).background(Theme.accent.opacity(0.8), in: .circle)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(source.subject.isEmpty ? "(no subject)" : source.subject).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                Text("\(source.fromName.isEmpty ? source.fromAddress : source.fromName) · \(MailDate.short(source.date))")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(8).background(Theme.field, in: .rect(cornerRadius: 10)).contentShape(.rect)
                    }
                    .buttonStyle(.plain).help("Show this message in the main window")
                }
                if turn.sent > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: turn.onDevice ? "lock.laptopcomputer" : "arrow.up.forward.app")
                        Text(turn.onDevice ? "Answered on this Mac from \(turn.sent) message\(turn.sent == 1 ? "" : "s")"
                                           : "\(turn.sent) message\(turn.sent == 1 ? "" : "s") sent to \(turn.destination), recorded in Network Activity")
                        if turn.truncated { Text("· long mail was shortened") }
                        Spacer()
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(answer, forType: .string)
                        }
                        .buttonStyle(.link)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    func open(_ message: StoredMessage) {
        model.openFromNotification(rowID: message.id)
        // Bring the main window forward so the message is visible.
        NSApp.windows.first { $0.canBecomeMain && $0.title != "Ask AI" }?.makeKeyAndOrderFront(nil)
    }
}
