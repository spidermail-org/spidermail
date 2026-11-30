import SpiderSync
import SwiftUI

struct AddAccountView: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var password = ""
    @State private var host = ""
    @State private var port = "993"
    @State private var security: TransportSecurity = .implicitTLS
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Email address", text: $email)
                    .textContentType(.emailAddress)
                    .onChange(of: email) { _, new in applyPreset(for: new) }
                SecureField("App password", text: $password)
            } header: {
                Text("Add an account")
            } footer: {
                Text("Use an app password from your provider (Gmail, iCloud, Yahoo, Fastmail). It is kept in your Keychain; spider-mail talks only to your mail server.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Incoming mail (IMAP)") {
                TextField("Server", text: $host)
                TextField("Port", text: $port)
                Picker("Security", selection: $security) {
                    Text("TLS").tag(TransportSecurity.implicitTLS)
                    Text("STARTTLS").tag(TransportSecurity.startTLS)
                    Text("None (local test server)").tag(TransportSecurity.plainText)
                }
            }
            if let error {
                Text(error).foregroundStyle(.red).font(.callout)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(working ? "Signing in..." : "Sign In") { Task { await signIn() } }
                    .disabled(working || email.isEmpty || password.isEmpty || host.isEmpty || Int(port) == nil)
            }
        }
    }

    func applyPreset(for email: String) {
        guard let preset = ProviderPresets.imap(for: email) else { return }
        host = preset.host
        port = String(preset.port)
        security = preset.security
    }

    func signIn() async {
        working = true
        defer { working = false }
        error = nil
        let config = AccountConfig(
            email: email, displayName: email,
            imap: ServerEndpoint(host: host, port: Int(port) ?? 993, security: security),
            username: email
        )
        do {
            try await model.addAccount(config, password: password)
        } catch {
            self.error = "Could not sign in: \(error)"
        }
    }
}
