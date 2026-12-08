import SpiderSync
import SwiftUI

/// Field + button for a licence key, used on the trial-ended screen and in Settings.
struct LicenseKeyEntry: View {
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var checking = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "key").foregroundStyle(.secondary)
                TextField("Paste your licence key", text: $key)
                    .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                    .onSubmit(apply)
                    .onChange(of: key) { _, _ in failed = false }
                Button(action: apply) {
                    Text(checking ? "Checking…" : "Use Key").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(key.isEmpty ? Theme.accent.opacity(0.35) : Theme.accent, in: .capsule)
                }
                .buttonStyle(.plain).disabled(key.isEmpty || checking)
            }
            .padding(.leading, 12).padding(.trailing, 5).frame(height: 38)
            .background(Theme.field, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(failed ? Color.red.opacity(0.7) : Theme.cardBorder, lineWidth: failed ? 1 : 0.5))
            if failed {
                Text("That key is not valid for this version of Spider Mail. Copy the whole key, from SM1- to the end.")
                    .font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func apply() {
        guard !key.isEmpty, !checking else { return }
        checking = true
        Task {
            failed = !(await model.useLicense(key))
            checking = false
            if !failed { key = "" }
        }
    }
}

/// The trial is over and there is no key: this covers the window. Mail already on this Mac stays
/// where it is; nothing is deleted.
struct PaywallView: View {
    var body: some View {
        ZStack {
            Theme.windowGradient.ignoresSafeArea()
            VStack(spacing: 22) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
                VStack(spacing: 8) {
                    Text("Your free trial has ended").font(.system(size: 26, weight: .bold))
                    Text("Spider Mail is a one-time purchase, with no subscription. Your mail, drafts and settings are still on this Mac and come back as soon as you enter a key.")
                        .font(.system(size: 14.5)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 12) {
                    LicenseKeyEntry()
                    Text("The key is checked on this Mac. Spider Mail does not contact anyone to verify it.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16).frame(maxWidth: 460).card()
                HStack(spacing: 14) {
                    if let url = Licensing.pricingURL {
                        Button { BrowserHandoff.open(url, reason: "Buy a licence") } label: {
                            Text("Buy a Licence").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 26).frame(height: 40).background(Theme.accent, in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                    if let url = Licensing.recoverURL {
                        Button("I bought one, find my key") { BrowserHandoff.open(url, reason: "Find a licence key") }
                            .buttonStyle(.plain).font(.system(size: 13.5, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: 560)
            .padding(40)
        }
    }
}

/// "5 days left in your trial" in the sidebar, with the way to buy.
struct TrialChip: View {
    let daysLeft: Int

    var body: some View {
        Button {
            if let url = Licensing.pricingURL { BrowserHandoff.open(url, reason: "Buy a licence") }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "hourglass").font(.system(size: 12)).foregroundStyle(Theme.accent)
                Text(daysLeft == 1 ? "Trial: last day" : "Trial: \(daysLeft) days left").font(.system(size: 12.5, weight: .medium))
                Spacer(minLength: 0)
                Text("Buy").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(Theme.selection, in: .rect(cornerRadius: 9))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(Licensing.pricingURL == nil)
        .accessibilityLabel("Free trial, \(daysLeft) days left. Buy a licence.")
    }
}

/// Settings > Licence.
struct LicenseSettingsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            switch model.license {
            case .notRequired:
                Label("This build does not need a licence.", systemImage: "checkmark.seal")
                Text("It was built without a licence check, as a build from the source code is.")
                    .font(.caption).foregroundStyle(.secondary)
            case .licensed(let info):
                Label("Licensed. Thank you.", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.accent)
                LabeledContent("Purchase", value: info.txn)
                LabeledContent("Issued", value: info.at)
            case .trial(let days):
                Label(days == 1 ? "Free trial: last day" : "Free trial: \(days) days left", systemImage: "hourglass")
                LicenseKeyEntry()
                buyRow
            case .expired:
                Label("The free trial has ended", systemImage: "hourglass.bottomhalf.filled")
                LicenseKeyEntry()
                buyRow
            }
            Text("A licence is a one-time purchase. The key is checked on this Mac with a signature; Spider Mail never contacts a server to verify it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var buyRow: some View {
        HStack {
            if let url = Licensing.pricingURL {
                Button("Buy a Licence…") { BrowserHandoff.open(url, reason: "Buy a licence") }
            }
            if let url = Licensing.recoverURL {
                Button("Find My Key…") { BrowserHandoff.open(url, reason: "Find a licence key") }
            }
        }
    }
}
