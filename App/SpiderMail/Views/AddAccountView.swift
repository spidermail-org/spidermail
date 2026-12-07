import SpiderSync
import SwiftUI

struct AddAccountView: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var password = ""
    @State private var host = ""
    @State private var port = "993"
    @State private var security: TransportSecurity = .implicitTLS
    @State private var smtpHost = ""
    @State private var smtpPort = "465"
    @State private var smtpSecurity: TransportSecurity = .implicitTLS
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Button {
                    Task { await signInWithGoogle() }
                } label: {
                    Label("Sign in with Google (Gmail, Google Workspace)", systemImage: "person.badge.key")
                }
                .disabled(working || !model.googleSignInAvailable || !email.contains("@"))
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.googleSignInAvailable
                         ? "Type your address below first. Your browser opens Google's own sign-in page; spider-mail never sees your Google password. No app password needed."
                         : "Google sign-in needs a Google client ID in this build (SPIDER_GOOGLE_CLIENT_ID). Gmail works with an app password below.")
                        .font(.caption).foregroundStyle(.secondary)
                    if model.googleSignInAvailable { GoogleDataNotice() }
                }
            }
            Section {
                Button {
                    Task { await signInWithMicrosoft() }
                } label: {
                    Label("Sign in with Microsoft (Outlook.com, Microsoft 365)", systemImage: "person.badge.key")
                }
                .disabled(working || !model.microsoftSignInAvailable || !email.contains("@"))
            } footer: {
                Text(model.microsoftSignInAvailable
                     ? "Type your address below first. Your browser opens Microsoft's own sign-in page; spider-mail never sees your Microsoft password. Outlook.com: turn on IMAP first in Outlook.com › Settings › Mail › Forwarding and IMAP."
                     : "Microsoft sign-in needs an app registration ID in this build (SPIDER_MICROSOFT_CLIENT_ID). Other providers work with an app password below.")
                    .font(.caption).foregroundStyle(.secondary)
            }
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
            Section("Outgoing mail (SMTP)") {
                TextField("Server", text: $smtpHost)
                TextField("Port", text: $smtpPort)
                Picker("Security", selection: $smtpSecurity) {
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
            if !model.accounts.isEmpty {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.showAddAccount = false }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(working ? "Signing in..." : "Sign In") { Task { await signIn() } }
                    .disabled(working || email.isEmpty || password.isEmpty || host.isEmpty || Int(port) == nil)
            }
        }
    }

    func signInWithGoogle() async {
        working = true
        defer { working = false }
        error = nil
        do {
            try await model.signInWithGoogle(email: email.trimmingCharacters(in: .whitespaces))
        } catch {
            self.error = "Google sign-in failed: \(error)"
        }
    }

    func signInWithMicrosoft() async {
        working = true
        defer { working = false }
        error = nil
        do {
            try await model.signInWithMicrosoft(email: email.trimmingCharacters(in: .whitespaces))
        } catch {
            self.error = "Microsoft sign-in failed: \(error)"
        }
    }

    func applyPreset(for email: String) {
        if let preset = ProviderPresets.imap(for: email) {
            host = preset.host
            port = String(preset.port)
            security = preset.security
        }
        if let preset = ProviderPresets.smtp(for: email) {
            smtpHost = preset.host
            smtpPort = String(preset.port)
            smtpSecurity = preset.security
        }
    }

    func signIn() async {
        working = true
        defer { working = false }
        error = nil
        let config = AccountConfig(
            email: email, displayName: email,
            imap: ServerEndpoint(host: host, port: Int(port) ?? 993, security: security),
            smtp: smtpHost.isEmpty ? nil : ServerEndpoint(host: smtpHost, port: Int(smtpPort) ?? 465, security: smtpSecurity),
            username: email
        )
        do {
            try await model.addAccount(config, password: password)
        } catch {
            self.error = "Could not sign in: \(error)"
        }
    }
}
