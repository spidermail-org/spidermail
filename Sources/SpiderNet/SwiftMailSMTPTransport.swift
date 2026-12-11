import Foundation
import SpiderSync
import SwiftMail

/// `SMTPTransport` on SwiftMail's `SMTPServer`: one connection per send (simple, and a send is
/// rare compared to reading). Maps SwiftMail's retry classification onto `SendFailure`.
public struct SwiftMailSMTPTransport: SMTPTransport {
    public let endpoint: ServerEndpoint
    public let username: String
    let credential: MailCredential
    let ledger: NetworkLedger?
    let accountID: String?

    public init(endpoint: ServerEndpoint, username: String, password: String, ledger: NetworkLedger? = nil, accountID: String? = nil) {
        self.init(endpoint: endpoint, username: username, credential: .password(password), ledger: ledger, accountID: accountID)
    }

    public init(endpoint: ServerEndpoint, username: String, credential: MailCredential, ledger: NetworkLedger? = nil, accountID: String? = nil) {
        self.endpoint = endpoint
        self.username = username
        self.credential = credential
        self.ledger = ledger
        self.accountID = accountID
    }

    public func send(_ message: OutgoingMessage) async throws {
        ledger?.record(.smtp, endpoint: endpoint, accountID: accountID,
                       detail: "Send to \(message.allRecipients.count) recipient\(message.allRecipients.count == 1 ? "" : "s")")
        let server = SMTPServer(host: endpoint.host, port: endpoint.port, transportSecurity: endpoint.security.swiftMail)
        // Reaching the server at all is its own step, with its own plain message: networks that
        // block the sending ports (seen on the owner's: 465 and 587 timed out for every provider
        // while IMAP worked) otherwise fail with an error that says nothing a person can use.
        do {
            try await server.connect()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try? await server.disconnect()
            throw SendFailure.retryable("Can't reach \(endpoint.host) on port \(endpoint.port). This network may block sending mail.")
        }
        do {
            switch credential {
            case .password(let password): try await server.login(username: username, password: password)
            case .oauth(let tokens): try await server.authenticateXOAUTH2(email: username, accessToken: try await tokens.accessToken())
            }
            _ = try await server.sendEmail(message.swiftMailEmail)
            try? await server.disconnect()
        } catch let error as SMTPSendError {
            try? await server.disconnect()
            switch error.retryDisposition {
            case .retryable: throw SendFailure.retryable(error.description)
            case .permanent: throw SendFailure.permanent(error.description)
            case .unsafeToRetry: throw SendFailure.unsafeToRetry(error.description)
            }
        } catch let error as SMTPError {
            // Before the mail transaction started: nothing was sent.
            try? await server.disconnect()
            switch error {
            // sendFailed here is the message itself being refused before submission (a header that
            // does not validate): trying again cannot help.
            case .authenticationFailed, .invalidEmailAddress, .messageTooLarge, .sendFailed:
                throw SendFailure.permanent(error.localizedDescription)
            default:
                throw SendFailure.retryable(error.localizedDescription)
            }
        } catch is CancellationError {
            try? await server.disconnect()
            throw CancellationError()
        } catch {
            try? await server.disconnect()
            throw SendFailure.retryable(String(describing: error))
        }
    }
}

extension OutgoingMessage {
    /// The SwiftMail model of this message, used for both SMTP and the Sent copy so both carry
    /// the same Message-ID and threading headers.
    var swiftMailEmail: Email {
        var headers: [String: String] = [:]
        if let inReplyTo { headers["In-Reply-To"] = inReplyTo }
        if !references.isEmpty { headers["References"] = references.joined(separator: " ") }
        var email = Email(
            sender: from.swiftMail,
            recipients: to.map(\.swiftMail),
            ccRecipients: cc.map(\.swiftMail),
            bccRecipients: bcc.map(\.swiftMail),
            subject: subject,
            textBody: text,
            htmlBody: htmlBody,
            attachments: attachments.isEmpty ? nil : attachments.map {
                Attachment(filename: $0.filename, mimeType: $0.mimeType, data: $0.data)
            }
        )
        email.additionalHeaders = headers.isEmpty ? nil : headers
        email.messageID = MessageID(messageID)
        return email
    }
}

extension MailAddress {
    var swiftMail: EmailAddress { EmailAddress(name: name, address: address) }
}
