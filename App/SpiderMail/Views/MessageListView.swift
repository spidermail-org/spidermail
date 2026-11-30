import SpiderStore
import SpiderSync
import SwiftUI

struct MessageListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @AppStorage("singleKeyShortcuts") private var singleKeyShortcuts = true
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var model = model
        List(model.messages, id: \.id, selection: $model.selection) { message in
            MessageRow(message: message, badge: badge(for: message))
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search all folders")
        .searchFocused($searchFocused)
        .onKeyPress(phases: .down) { press in handleKey(press) }
        .contextMenu(forSelectionType: Int64.self) { ids in
            // Right-clicking a row outside the selection acts on that row alone.
            if !ids.isEmpty {
                Button("Archive") { act(on: ids) { model.archive() } }
                Button(model.inTrashOrJunk ? "Delete Permanently…" : "Move to Trash") { act(on: ids) { model.trash() } }
                Divider()
                Button("Flag / Unflag") { act(on: ids) { model.toggleFlag() } }
                Button("Mark as Read / Unread") { act(on: ids) { model.toggleRead() } }
            }
        }
        .listStyle(.inset)
        .safeAreaInset(edge: .bottom) {
            if let offer = model.undoOffer {
                UndoBar(offer: offer)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: model.undoOffer)
        .overlay {
            if model.messages.isEmpty, model.isSearching {
                ContentUnavailableView.search(text: model.searchText)
            } else if model.messages.isEmpty, model.selectedFolder != nil {
                ContentUnavailableView("No Messages", systemImage: "tray")
            }
        }
        .navigationTitle(model.isSearching ? "Search" : model.title(of: model.selectedFolder))
    }
}

extension MessageListView {
    /// Where a row comes from, when the list mixes folders or accounts.
    func badge(for message: StoredMessage) -> String? {
        let multi = model.accounts.count > 1
        if model.isSearching { return multi ? "\(message.accountID) · \(message.mailbox)" : message.mailbox }
        if model.selectedFolder == .allInboxes { return message.accountID }
        return nil
    }

    /// Gmail-style single keys. Only reaches here while the list has focus, so typing in a
    /// text field never triggers them; modified keys (⌘, ⌃, ⌥) are left to the menus.
    func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard singleKeyShortcuts, press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        switch press.characters {
        case "j": move(by: 1)
        case "k": move(by: -1)
        case "e": model.archive()
        case "#": model.trash()
        case "s": model.toggleFlag()
        case "I": if !model.selectedMessages.isEmpty { model.perform(.markRead(true)) }
        case "U": if !model.selectedMessages.isEmpty { model.perform(.markRead(false)) }
        case "r": compose(.reply)
        case "a": compose(.replyAll)
        case "f": compose(.forward)
        case "c": compose(nil)
        case "/": searchFocused = true
        case "z": model.undo()
        default: return .ignored
        }
        return .handled
    }

    func move(by offset: Int) {
        let ids = model.messages.compactMap(\.id)
        guard !ids.isEmpty else { return }
        let current = model.selectedMessageID.flatMap { ids.firstIndex(of: $0) }
        let next = current.map { min(max($0 + offset, 0), ids.count - 1) } ?? 0
        model.selectedMessageID = ids[next]
    }

    func compose(_ kind: ComposeFactory.Kind?) {
        if kind != nil, model.selectedMessage == nil { return }
        Task { if let id = await model.startCompose(kind) { openWindow(id: "compose", value: id) } }
    }

    /// Context-menu actions apply to the row that was right-clicked.
    func act(on ids: Set<Int64>, _ action: () -> Void) {
        model.selection = ids
        action()
    }
}

struct UndoBar: View {
    @Environment(AppModel.self) private var model
    let offer: AppModel.UndoOffer

    var body: some View {
        HStack {
            Text(offer.label)
            Spacer()
            Button("Undo") { model.undo() }
                .keyboardShortcut("z", modifiers: .command)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
        .padding(10)
        .task(id: offer.id) {
            // A little longer than the move undo window, after which undo can't cancel the move.
            try? await Task.sleep(for: .seconds(6))
            model.dismissUndo(offer.id)
        }
    }
}

struct MessageRow: View {
    let message: StoredMessage
    var badge: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(message.seen ? Color.clear : Color.accentColor)
                .frame(width: 8, height: 8)
                .padding(.top, 5)
                .accessibilityLabel(message.seen ? "" : "Unread")
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(message.fromName.isEmpty ? message.fromAddress : message.fromName)
                        .fontWeight(message.seen ? .regular : .semibold)
                        .lineLimit(1)
                    Spacer()
                    if message.flagged { Image(systemName: "flag.fill").foregroundStyle(.orange).imageScale(.small) }
                    Text(Self.dateText(message.date)).font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text(message.subject.isEmpty ? "(no subject)" : message.subject).lineLimit(1)
                    if let badge {
                        Text(badge).font(.caption2).lineLimit(1).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.quaternary, in: .capsule)
                    }
                }
                if !message.snippet.isEmpty {
                    Text(message.snippet).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 3)
    }

    static func dateText(_ date: Date?) -> String {
        guard let date else { return "" }
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }
}
