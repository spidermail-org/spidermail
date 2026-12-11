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

    @State private var showServers = false

    private var provider: MailProvider? { model.addAccountProvider }
    /// The Microsoft row is hidden while this build has no Microsoft client ID: a dimmed button
    /// nobody can use only raises questions.
    private var showsMicrosoftRow: Bool { (provider?.showsMicrosoft ?? true) && model.microsoftSignInAvailable }
    private var showsProviderSignIn: Bool { (provider?.showsGoogle ?? true) || showsMicrosoftRow }
    private var hasAddress: Bool { email.contains("@") }
    private var canSignIn: Bool { !working && !email.isEmpty && !password.isEmpty && !host.isEmpty && Int(port) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(provider?.title ?? "Add an account").font(.system(size: 17, weight: .semibold))
                    Text("Spider Mail talks only to your mail provider.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer()
                // Always closable: an open sheet blocks Quit, so a sheet without Cancel left the
                // app impossible to quit once the last account was removed.
                RoundIconButton(systemImage: "xmark", help: "Cancel", tipAnchor: .trailing) { model.showAddAccount = false }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    labeled("Email address") {
                        TextField(provider?.placeholder ?? "you@example.com", text: $email)
                            .textContentType(.emailAddress)
                            .onChange(of: email) { _, new in applyPreset(for: new) }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        if provider?.showsGoogle ?? true {
                            providerButton("Continue with Google", mark: .google, detail: "Gmail, Google Workspace",
                                           available: model.googleSignInAvailable) { Task { await signInWithGoogle() } }
                        }
                        if showsMicrosoftRow {
                            providerButton("Continue with Microsoft", mark: .microsoft, detail: "Outlook.com, Microsoft 365",
                                           available: model.microsoftSignInAvailable) { Task { await signInWithMicrosoft() } }
                        }
                        if showsProviderSignIn { note(providerNote) }
                    }

                    if showsProviderSignIn { HStack(spacing: 10) {
                        Rectangle().fill(Theme.cardBorder).frame(height: 1)
                        Text("or use an app password").font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize()
                        Rectangle().fill(Theme.cardBorder).frame(height: 1)
                    } }

                    labeled("App password") {
                        SecureField("From your provider's security settings", text: $password)
                            .onSubmit { if canSignIn { Task { await signIn() } } }
                    }
                    note(passwordNote ?? "Gmail, iCloud, Yahoo and Fastmail give app passwords. It is kept in your Keychain.")

                    serverSettings

                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12.5)).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if model.googleSignInAvailable, provider?.showsGoogle ?? true {
                        GoogleDataNotice()
                            .padding(12)
                            .background(Theme.field, in: .rect(cornerRadius: 10))
                    }
                }
                .padding(.horizontal, 22).padding(.bottom, 16)
            }

            Rectangle().fill(Theme.cardBorder).frame(height: 1)
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button { Task { await signIn() } } label: {
                    Text(working ? "Signing in…" : "Sign In")
                        .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 20).frame(height: 34)
                        .background(canSignIn ? Theme.accent : Theme.accent.opacity(0.35), in: .capsule)
                }
                .buttonStyle(.plain)
                .disabled(!canSignIn)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(width: 480, height: 620)
        .background(Theme.card)
    }

    /// The Outlook note points at the Microsoft button, so it changes when that button is hidden.
    private var passwordNote: String? {
        if provider == .outlook && !showsMicrosoftRow {
            return "Microsoft sign-in is not in this build yet. An app password works only where your organisation allows it."
        }
        return provider?.passwordNote
    }

    private var providerNote: String {
        if !model.googleSignInAvailable && !showsMicrosoftRow {
            return "This build has no Google sign-in set up. Use an app password below."
        }
        if !hasAddress { return "Type your address first. Your browser then opens the provider's own sign-in page; Spider Mail never sees that password." }
        let base = "Your browser opens the provider's own sign-in page; Spider Mail never sees that password."
        return showsMicrosoftRow ? base + " Outlook.com: turn on IMAP first in its Settings › Mail › Forwarding and IMAP." : base
    }

    private var serverSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeOut(duration: 0.15)) { showServers.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(showServers ? 90 : 0))
                    Text("Server settings").font(.system(size: 12.5, weight: .medium))
                    Text(host.isEmpty ? "not filled in yet" : host).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if showServers {
                serverGroup("Incoming mail (IMAP)", host: $host, port: $port, security: $security)
                serverGroup("Outgoing mail (SMTP)", host: $smtpHost, port: $smtpPort, security: $smtpSecurity)
            }
        }
    }

    private func serverGroup(_ title: String, host: Binding<String>, port: Binding<String>, security: Binding<TransportSecurity>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                field { TextField("Server", text: host) }
                field { TextField("Port", text: port) }.frame(width: 70)
                Picker("Security", selection: security) {
                    Text("TLS").tag(TransportSecurity.implicitTLS)
                    Text("STARTTLS").tag(TransportSecurity.startTLS)
                    Text("None (local test)").tag(TransportSecurity.plainText)
                }
                .labelsHidden().frame(width: 130)
            }
        }
    }

    private func labeled(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
            field(content)
        }
    }

    private func field(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .textFieldStyle(.plain).font(.system(size: 13.5))
            .padding(.horizontal, 11).frame(height: 34)
            .background(Theme.field, in: .rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.cardBorder, lineWidth: 0.5))
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func providerButton(_ title: String, mark: ProviderMark, detail: String, available: Bool, action: @escaping () -> Void) -> some View {
        let enabled = available && hasAddress && !working
        return Button(action: action) {
            HStack(spacing: 10) {
                mark.frame(width: 16, height: 16).frame(width: 22)
                Text(title).font(.system(size: 13.5, weight: .medium))
                Text(available ? detail : "not set up in this build").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).frame(height: 40)
            .background(Theme.field, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.cardBorder, lineWidth: 0.5))
            .opacity(enabled ? 1 : 0.5)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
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
        // An address we have no servers for: show the fields that must be filled in by hand.
        if email.contains("@"), email.split(separator: "@").last?.contains(".") == true, ProviderPresets.imap(for: email) == nil {
            showServers = true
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

/// The provider's own mark on its sign-in row, so it is clear whose page opens. The only place
/// provider marks are used; onboarding tiles stay letters and symbols.
enum ProviderMark: View {
    case google, microsoft

    var body: some View {
        switch self {
        case .google:
            // Asset `GoogleG`: an SVG whose four paths each carry their own fill.
            Image("GoogleG").resizable().interpolation(.high).scaledToFit()
        case .microsoft:
            Grid(horizontalSpacing: 1, verticalSpacing: 1) {
                GridRow {
                    Color(red: 0xF2 / 255, green: 0x50 / 255, blue: 0x22 / 255)
                    Color(red: 0x7F / 255, green: 0xBA / 255, blue: 0x00 / 255)
                }
                GridRow {
                    Color(red: 0x00 / 255, green: 0xA4 / 255, blue: 0xEF / 255)
                    Color(red: 0xFF / 255, green: 0xB9 / 255, blue: 0x00 / 255)
                }
            }
        }
    }
}
