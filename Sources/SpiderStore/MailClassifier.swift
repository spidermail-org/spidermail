import Foundation

/// Inbox tabs. `social` and `forums` are only ever assigned by the mail server (Gmail's own
/// tabs); the rules below sort into Primary / Updates / Promos.
public enum MailCategory: String, Codable, Sendable, CaseIterable {
    case primary, updates, promos, social, forums

    public var title: String {
        switch self {
        case .primary: "Primary"
        case .social: "Social"
        case .promos: "Promos"
        case .updates: "Updates"
        case .forums: "Forums"
        }
    }
}

/// On-device, rule-based sorting into Primary / Updates / Promos. No model, no network:
/// every decision comes from headers and the sender address, so it is predictable and the
/// reason can be explained. When unsure, it says Primary (a person's mail must not be hidden).
public enum MailClassifier {
    public struct Signals: Sendable {
        public var fromAddress: String
        public var subject: String
        public var listUnsubscribe: Bool
        public var listID: String?
        public var precedence: String?
        public var autoSubmitted: String?

        public init(fromAddress: String, subject: String, listUnsubscribe: Bool,
                    listID: String? = nil, precedence: String? = nil, autoSubmitted: String? = nil) {
            self.fromAddress = fromAddress
            self.subject = subject
            self.listUnsubscribe = listUnsubscribe
            self.listID = listID
            self.precedence = precedence
            self.autoSubmitted = autoSubmitted
        }
    }

    static let automatedLocalParts = ["noreply", "no-reply", "donotreply", "do-not-reply", "mailer-daemon", "postmaster",
                                      "notifications", "notification", "notify", "alerts", "alert", "updates", "update",
                                      "receipts", "receipt", "billing", "invoice", "invoices", "orders", "order", "shipping",
                                      "security", "account", "accounts", "support", "automated", "bounce", "system"]
    static let promoLocalParts = ["news", "newsletter", "newsletters", "marketing", "offers", "offer", "deals", "promo",
                                  "promotions", "sales", "shop", "store", "hello", "info", "team", "digest"]
    /// Specific phrases only: "order" alone is common in marketing ("Order now"), "your order" is not.
    static let transactionalPhrases = ["receipt", "invoice", "your order", "order #", "order confirmation", "has shipped",
                                       "out for delivery", "was delivered", "verification", "verify your", "your code",
                                       " is your ", "password", "sign-in", "sign in", "new login", "security alert",
                                       "statement", "payment received", "payment failed", "booking", "reservation",
                                       "confirmation", "renewal", "ticket", "pull request", "merged", "commented on",
                                       "assigned to you", "build failed", "deploy", "reminder:"]
    /// List-Ids of tools that send notifications rather than marketing.
    static let notificationListHosts = ["github.com", "gitlab.com", "atlassian.net", "linear.app", "slack.com", "notion.so",
                                        "bitbucket.org", "sentry.io", "vercel.com", "google.com", "apple.com", "asana.com"]

    public static func classify(_ s: Signals) -> MailCategory {
        let address = s.fromAddress.lowercased()
        let local = String(address.split(separator: "@").first ?? "")
        let localWords = local.split(whereSeparator: { "._-+".contains($0) }).map(String.init)
        let subject = s.subject.lowercased()
        let precedence = s.precedence?.lowercased().trimmingCharacters(in: .whitespaces)
        let autoSubmitted = s.autoSubmitted?.lowercased().trimmingCharacters(in: .whitespaces)

        let automatedSender = automatedLocalParts.contains(local) || localWords.contains { automatedLocalParts.contains($0) }
        let promoSender = promoLocalParts.contains(local) || localWords.contains { promoLocalParts.contains($0) }
        let autoHeader = (autoSubmitted.map { $0 != "no" && !$0.isEmpty } ?? false)
            || ["bulk", "list", "junk"].contains(precedence ?? "")
        let isList = s.listUnsubscribe || s.listID != nil

        // A person writing directly: no list, no automation markers.
        guard automatedSender || autoHeader || isList || promoSender else { return .primary }

        // Transactional content wins over a marketing-looking sender: a shop's "Your order has
        // shipped" is an update, its "Order now" is a promo.
        let transactional = transactionalPhrases.contains { subject.contains($0) }
        let notificationList = s.listID.map { id in notificationListHosts.contains { id.lowercased().contains($0) } } ?? false
        if transactional || notificationList || (automatedSender && !promoSender) || autoSubmitted.map({ $0.hasPrefix("auto-") }) == true {
            return .updates
        }
        if isList || promoSender || precedence == "bulk" { return .promos }
        return .updates
    }

    // MARK: To Reply

    static let requestPhrases = ["can you", "could you", "would you", "will you", "please", "let me know", "confirm",
                                 "thoughts", "what do you think", "are you", "do you", "when can", "any update",
                                 "kannst du", "könnten sie", "pouvez-vous", "peux-tu", "puedes", "podrías"]

    /// Whether a person's message asks something of you (a question or a request).
    public static func asksSomething(subject: String, newText: String) -> Bool {
        let text = (newText.isEmpty ? subject : newText).lowercased()
        return text.contains("?") || requestPhrases.contains { text.contains($0) }
    }
}
