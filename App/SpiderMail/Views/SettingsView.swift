import SwiftUI

struct SettingsView: View {
    @AppStorage("singleKeyShortcuts") private var singleKeyShortcuts = true

    var body: some View {
        Form {
            Section("Keyboard") {
                Toggle("Single-key shortcuts (Gmail style)", isOn: $singleKeyShortcuts)
                Text("In the message list: j/k next and previous, e archive, # trash, s flag, I/U read/unread, r reply, a reply all, f forward, c compose, / search, z undo.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
    }
}
