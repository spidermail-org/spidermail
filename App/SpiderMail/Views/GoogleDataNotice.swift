import SwiftUI

/// What Spider Mail does with Gmail data, shown inside the app where Google sign-in starts and in
/// Settings. Google's Gmail policy requires this statement in the application itself, not only in
/// the privacy policy. Every sentence must stay true of the code; it mirrors the site's /privacy page.
struct GoogleDataNotice: View {
    static let text = """
        Spider Mail's use of information received from Google APIs adheres to the Google API Services \
        User Data Policy, including the Limited Use requirements. Your Gmail is read, sent and organised \
        only as you direct in this app. It is stored on this Mac, encrypted, and is never sent to the \
        makers of Spider Mail, who run no server for it. It is not used for advertising, not sold, and \
        not used to train AI models.
        """

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Self.text)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let host = AppModel.siteHost, let url = URL(string: "https://\(host)/privacy") {
                Button("Privacy Policy") { BrowserHandoff.open(url, reason: "Privacy policy") }
                    .buttonStyle(.link).font(.caption)
            }
        }
    }
}
