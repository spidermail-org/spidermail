import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("singleKeyShortcuts") private var singleKeyShortcuts = true
    @State private var imageSenders: [String] = []

    var body: some View {
        Form {
            Section("Signatures") {
                if model.accounts.isEmpty {
                    Text("Add an account first.").foregroundStyle(.secondary)
                }
                ForEach(model.accounts) { account in
                    SignatureEditor(account: account)
                }
                Text("Added below where you type in new messages, replies and forwards, after a \"-- \" line. Stored in the encrypted mail database on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Images") {
                if imageSenders.isEmpty {
                    Text("No senders yet. In a message, open the Images menu and choose Always Load Images.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(imageSenders, id: \.self) { address in
                    HStack {
                        Text(address)
                        Spacer()
                        Button("Remove") {
                            model.stopImages(from: address)
                            imageSenders = model.imageSenders()
                        }
                        .buttonStyle(.link)
                    }
                }
                Text("Their images load automatically only when your mail provider confirms the message is really from them. Tracking pixels are removed either way.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Keyboard") {
                Toggle("Single-key shortcuts (Gmail style)", isOn: $singleKeyShortcuts)
                Text("In the message list: j/k next and previous, e archive, # trash, s flag, I/U read/unread, r reply, a reply all, f forward, c compose, / search, z undo.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Search") {
                Text("Combine words with filters: from:name, is:unread, is:read, is:flagged, has:attachment. For example: invoice from:northwind has:attachment")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { imageSenders = model.imageSenders() }
        .frame(width: 500)
    }
}

/// One account's signature. Saved half a second after typing stops, and when the editor closes.
private struct SignatureEditor: View {
    @Environment(AppModel.self) private var model
    let account: AccountConfig
    @State private var text = ""
    @State private var loaded = false
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.accounts.count > 1 ? account.email : "Signature").font(.callout.weight(.medium))
            TextEditor(text: $text)
                .font(.system(size: 13))
                .frame(minHeight: 64, maxHeight: 120)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Theme.field, in: .rect(cornerRadius: 8))
                .accessibilityLabel("Signature for \(account.email)")
        }
        .onAppear {
            guard !loaded else { return }
            text = model.signature(for: account.id) ?? ""
            loaded = true
        }
        .onChange(of: text) { _, new in
            guard loaded else { return }
            saveTask?.cancel()
            saveTask = Task {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                model.setSignature(new, for: account.id)
            }
        }
        .onDisappear {
            saveTask?.cancel()
            if loaded { model.setSignature(text, for: account.id) }
        }
    }
}
