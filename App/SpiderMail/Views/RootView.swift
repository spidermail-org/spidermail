import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } content: {
            MessageListView()
                .navigationSplitViewColumnWidth(min: 280, ideal: 340)
        } detail: {
            ReaderView()
        }
        .toolbar {
            ToolbarItem(placement: .status) {
                if !model.status.isEmpty {
                    Text(model.status).font(.callout).foregroundStyle(.secondary).fixedSize()
                }
            }
        }
        .sheet(isPresented: $model.showAddAccount) {
            AddAccountView().environment(model)
        }
        .alert("Something went wrong", isPresented: .constant(model.lastError != nil)) {
            Button("OK") { model.dismissError() }
        } message: {
            Text(model.lastError ?? "")
        }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selectedFolder) {
            if let account = model.account {
                Section(account.email) {
                    ForEach(model.folders, id: \.name) { folder in
                        Label(folder.name, systemImage: Self.icon(for: folder.role))
                            .badge(model.unread[folder.name] ?? 0)
                            .tag(folder.name)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    static func icon(for role: String?) -> String {
        switch role {
        case "inbox": "tray"
        case "sent": "paperplane"
        case "drafts": "doc"
        case "trash": "trash"
        case "junk": "xmark.bin"
        case "archive": "archivebox"
        case "flagged": "flag"
        case "all": "tray.2"
        default: "folder"
        }
    }
}
