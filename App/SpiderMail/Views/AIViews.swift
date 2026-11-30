import SpiderAI
import SwiftUI

/// The AI menu in the reader header. With AI off it only offers the way to Settings.
struct AIMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            if model.aiEnabled {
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
