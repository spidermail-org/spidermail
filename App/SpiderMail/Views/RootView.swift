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
            ToolbarItemGroup(placement: .primaryAction) {
                let message = model.selectedMessage
                Button { model.archive() } label: { Label("Archive", systemImage: "archivebox") }
                    .keyboardShortcut("a", modifiers: [.control, .command])
                    .help("Archive (⌃⌘A)")
                    .disabled(message == nil)
                Button { model.trash() } label: { Label("Trash", systemImage: "trash") }
                    .keyboardShortcut(.delete, modifiers: [])
                    .help("Move to Trash (Delete)")
                    .disabled(message == nil)
                Button { model.toggleFlag() } label: {
                    Label(message?.flagged == true ? "Unflag" : "Flag", systemImage: message?.flagged == true ? "flag.slash" : "flag")
                }
                .keyboardShortcut("l", modifiers: [.shift, .command])
                .help("Flag (⇧⌘L)")
                .disabled(message == nil)
                Button { model.toggleRead() } label: {
                    Label(message?.seen == false ? "Mark as Read" : "Mark as Unread",
                          systemImage: message?.seen == false ? "envelope.open" : "envelope.badge")
                }
                .keyboardShortcut("u", modifiers: [.shift, .command])
                .help("Mark as Read/Unread (⇧⌘U)")
                .disabled(message == nil)
            }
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
