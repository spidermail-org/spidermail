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
            ToolIcon(systemImage: "sparkles")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .tip(model.aiEnabled ? "AI: summarize or translate" : "AI is off. Turn it on in Settings.", anchor: .trailing)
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

    /// The four rewrites sit in the open as buttons. Only when the window is too narrow for them
    /// do they fold back into one sparkle menu. With AI off there is just the (disabled) sparkle.
    var body: some View {
        Group {
            if model.aiEnabled {
                ViewThatFits(in: .horizontal) {
                    buttons
                    menu
                }
            } else {
                menu
            }
        }
        .disabled(working || !model.aiEnabled)
    }

    private var buttons: some View {
        HStack(spacing: 4) {
            if working { ProgressView().controlSize(.small).frame(width: 18) }
            else { Image(systemName: "sparkles").font(.system(size: 12)).foregroundStyle(Theme.accent).frame(width: 18) }
            ForEach(MailAI.Style.allCases, id: \.self) { style in
                Button { Task { await rewrite(style) } } label: {
                    Text(style.label).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 9).frame(height: 24)
                        .background(Theme.field, in: .rect(cornerRadius: 8))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .tip("Rewrite the selection, or the whole message, with AI. Quoted text is left alone.", anchor: .trailing)
    }

    private var menu: some View {
        Menu {
            ForEach(MailAI.Style.allCases, id: \.self) { style in
                Button(style.label) { Task { await rewrite(style) } }
            }
        } label: {
            if working { ProgressView().controlSize(.small) } else { Image(systemName: "sparkles") }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .tip(model.aiEnabled ? "Rewrite with AI" : "AI is off. Turn it on in Settings.", anchor: .trailing)
    }

    private func rewrite(_ style: MailAI.Style) async {
        guard let (range, text) = controller.rewriteTarget(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        working = true
        defer { working = false }
        if let new = await model.rewrite(text, style: style) { controller.replace(range, with: new) }
    }
}
