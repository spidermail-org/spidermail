import SpiderStore
import SwiftUI

/// Everything AI agents did through the MCP server in the last 30 days: what they read and what
/// they changed. The counterpart of Network Activity for agent access.
struct AgentActivityView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AgentSettings.readKey) private var allowRead = false
    @AppStorage(AgentSettings.changesKey) private var allowChanges = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Agent Activity").font(.title3.weight(.semibold))
                    Text(allowRead ? (allowChanges ? "Agents may read and change mail. They cannot send or delete permanently."
                                                   : "Agents may read mail. They cannot change, send or delete anything.")
                                   : "Agent access is off.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Clear") { model.clearAgentActions() }.disabled(model.agentActions.isEmpty)
            }
            .padding(14)
            Divider()
            if model.agentActions.isEmpty {
                ContentUnavailableView("No agent activity", systemImage: "sparkles",
                                       description: Text("When an AI agent reads or changes mail through Spider Mail, it is listed here."))
            } else {
                List(model.agentActions) { action in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: action.changed ? "pencil.circle.fill" : "eye")
                            .foregroundStyle(action.changed ? Theme.flag : Color.secondary)
                            .help(action.changed ? "Changed something" : "Read only")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(action.summary).lineLimit(2)
                            Text("\(action.client) · \(action.tool)\(action.accountID.map { " · \($0)" } ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(action.at.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(minWidth: 560, minHeight: 360)
        .onAppear { model.reloadAgentActions() }
    }
}
