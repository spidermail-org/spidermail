import SpiderSync
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    func compose(_ kind: ComposeFactory.Kind?) {
        Task {
            if let id = await model.startCompose(kind) { openWindow(id: "compose", value: id) }
        }
    }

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
            ToolbarItemGroup(placement: .navigation) {
                Button { compose(nil) } label: { Label("New Message", systemImage: "square.and.pencil") }
                    .keyboardShortcut("n", modifiers: .command)
                    .help("New Message (⌘N)")
                    .disabled(model.account == nil)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                let message = model.selectedMessage
                let any = !model.selectedMessages.isEmpty
                Button { compose(.reply) } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                    .keyboardShortcut("r", modifiers: .command)
                    .help("Reply (⌘R)")
                    .disabled(message == nil)
                Button { compose(.replyAll) } label: { Label("Reply All", systemImage: "arrowshape.turn.up.left.2") }
                    .keyboardShortcut("r", modifiers: [.shift, .command])
                    .help("Reply All (⇧⌘R)")
                    .disabled(message == nil)
                Button { compose(.forward) } label: { Label("Forward", systemImage: "arrowshape.turn.up.right") }
                    .keyboardShortcut("f", modifiers: [.shift, .command])
                    .help("Forward (⇧⌘F)")
                    .disabled(message == nil)
                Divider()
                Button { model.archive() } label: { Label("Archive", systemImage: "archivebox") }
                    .keyboardShortcut("a", modifiers: [.control, .command])
                    .help("Archive (⌃⌘A)")
                    .disabled(!any)
                Button { model.trash() } label: {
                    Label(model.inTrashOrJunk ? "Delete Permanently" : "Trash", systemImage: model.inTrashOrJunk ? "trash.slash" : "trash")
                }
                .keyboardShortcut(.delete, modifiers: [])
                .help(model.inTrashOrJunk ? "Delete Permanently (Delete)" : "Move to Trash (Delete)")
                .disabled(!any)
                Button { model.toggleFlag() } label: {
                    Label(message?.flagged == true ? "Unflag" : "Flag", systemImage: message?.flagged == true ? "flag.slash" : "flag")
                }
                .keyboardShortcut("l", modifiers: [.shift, .command])
                .help("Flag (⇧⌘L)")
                .disabled(!any)
                Button { model.toggleRead() } label: {
                    Label(message?.seen == false ? "Mark as Read" : "Mark as Unread",
                          systemImage: message?.seen == false ? "envelope.open" : "envelope.badge")
                }
                .keyboardShortcut("u", modifiers: [.shift, .command])
                .help("Mark as Read/Unread (⇧⌘U)")
                .disabled(!any)
            }
            ToolbarItem(placement: .status) {
                if !model.status.isEmpty {
                    Text(model.status).font(.callout).foregroundStyle(.secondary).fixedSize()
                }
            }
        }
        .onChange(of: model.draftToOpen) { _, id in
            guard let id else { return }
            openWindow(id: "compose", value: id)
            model.draftToOpen = nil
        }
        .confirmationDialog(
            model.selectedMessages.count == 1 ? "Delete this message permanently?" : "Delete \(model.selectedMessages.count) messages permanently?",
            isPresented: $model.confirmPermanentDelete
        ) {
            Button("Delete Permanently", role: .destructive) { model.deletePermanentlyConfirmed() }
        } message: {
            Text("They are removed from the server and cannot be recovered.")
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
    @Environment(\.openWindow) private var openWindow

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
            if !model.drafts.isEmpty {
                Section("Drafts on this Mac") {
                    ForEach(model.drafts) { draft in
                        Button { openWindow(id: "compose", value: draft.id) } label: {
                            Label(draft.subject, systemImage: draft.note == nil ? "doc.text" : "exclamationmark.triangle")
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help(draft.note ?? "Open draft")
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
