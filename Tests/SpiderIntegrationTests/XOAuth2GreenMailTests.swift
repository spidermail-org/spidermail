import Foundation
import SpiderStore
import SpiderNet
import SpiderSync
import Testing

/// IMAP and SMTP over XOAUTH2 with the token provider. GreenMail accepts the user's password
/// as the bearer token (and rejects anything else), so this exercises the real XOAUTH2 path.
/// Skipped unless SPIDER_GREENMAIL=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPIDER_GREENMAIL"] == "1"), .timeLimit(.minutes(1)))
struct XOAuth2GreenMailTests {
    let base: AccountSyncerGreenMailTests

    init() async throws {
        base = try await AccountSyncerGreenMailTests()
    }

    func provider(token: String) -> AccessTokenProvider {
        AccessTokenProvider(
            tokens: OAuthTokens(accessToken: token, refreshToken: nil, expiresAt: Date().addingTimeInterval(3600)),
            client: OAuthClient(provider: .microsoft(clientID: "unused"), ledger: nil),
            onRefresh: { _ in })
    }

    @Test func syncAndSendWithBearerTokens() async throws {
        let tokens = provider(token: base.user)
        let store = try base.tempStore()
        let session = try await SwiftMailIMAPSession.connect(endpoint: base.endpoint, username: base.user, credential: .oauth(tokens))
        let smtp = SwiftMailSMTPTransport(endpoint: .init(host: "127.0.0.1", port: 3025, security: .plainText),
                                          username: base.user, credential: .oauth(tokens))
        let syncer = AccountSyncer(accountID: base.user, store: store, session: session, initialWindow: 300, smtp: smtp)
        try await syncer.syncFolderList()
        _ = try await syncer.syncFolder("INBOX")

        let me = MailAddress(address: base.user)
        let subject = "XOAUTH2 probe \(UUID().uuidString.prefix(8))"
        _ = try await syncer.queueSend(OutgoingMessage(from: me, to: [me], subject: subject, text: "sent with a bearer token"), fromDraft: nil, delay: 0)
        #expect(try await syncer.flushSends().sent == 1)
        _ = try await syncer.syncFolder("INBOX")
        #expect(try store.messages(accountID: base.user, mailbox: "INBOX", limit: 400).contains { $0.subject == subject })
        await session.disconnect()
    }

    @Test func wrongTokenIsRejected() async throws {
        await #expect(throws: (any Error).self) {
            _ = try await SwiftMailIMAPSession.connect(endpoint: base.endpoint, username: base.user, credential: .oauth(provider(token: "expired-or-forged")))
        }
    }
}
