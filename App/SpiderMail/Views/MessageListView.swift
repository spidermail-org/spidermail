import SpiderStore
import SwiftUI

struct MessageListView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(model.messages, id: \.id, selection: $model.selectedMessageID) { message in
            MessageRow(message: message)
        }
        .listStyle(.inset)
        .overlay {
            if model.messages.isEmpty, model.selectedFolder != nil {
                ContentUnavailableView("No Messages", systemImage: "tray")
            }
        }
        .navigationTitle(model.selectedFolder ?? "Spider Mail")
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
