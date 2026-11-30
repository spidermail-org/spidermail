import SpiderStore
import SwiftUI

struct MessageListView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(model.messages, id: \.id, selection: $model.selection) { message in
            MessageRow(message: message)
        }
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
            if model.messages.isEmpty, model.selectedFolder != nil {
                ContentUnavailableView("No Messages", systemImage: "tray")
            }
        }
        .navigationTitle(model.selectedFolder ?? "Spider Mail")
    }
}

extension MessageListView {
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
                Text(message.subject.isEmpty ? "(no subject)" : message.subject)
                    .lineLimit(1)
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
