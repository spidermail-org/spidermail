import Foundation

/// How to leave a mailing list, chosen from its List-Unsubscribe headers.
public enum UnsubscribeMethod: Equatable, Sendable {
    /// RFC 8058: one POST, no page, no cookies. Needs List-Unsubscribe-Post and an https URL.
    case oneClick(URL)
    /// RFC 2369 mailto: an email to the list's address, sent like any other message.
    case email(to: String, subject: String, body: String)
    /// Only a web page is offered; it must be opened in the browser, which the list then sees.
    case webPage(URL)

    /// The quietest method the list offers: one-click, then email, then the web page.
    public static func best(listUnsubscribe header: String?, oneClickPost: Bool) -> UnsubscribeMethod? {
        guard let header else { return nil }
        let urls = header.split(separator: ",").compactMap { part -> URL? in
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("<"), trimmed.hasSuffix(">") else { return nil }
            return URL(string: String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces))
        }
        let https = urls.first { $0.scheme?.lowercased() == "https" }
        if oneClickPost, let https { return .oneClick(https) }
        if let mailto = urls.first(where: { $0.scheme?.lowercased() == "mailto" }), let email = Self.parseMailto(mailto) {
            return email
        }
        if let web = https ?? urls.first(where: { $0.scheme?.lowercased() == "http" }) { return .webPage(web) }
        return nil
    }

    static func parseMailto(_ url: URL) -> UnsubscribeMethod? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let address = components.path.removingPercentEncoding ?? components.path
        guard address.contains("@") else { return nil }
        let query = Dictionary((components.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        return .email(to: address, subject: query["subject"].flatMap { $0.isEmpty ? nil : $0 } ?? "unsubscribe", body: query["body"] ?? "")
    }

    /// One line for the confirmation dialog, saying exactly what will happen.
    public var explanation: String {
        switch self {
        case .oneClick(let url): "A single request goes to \(url.host ?? "the list"). No page opens and no cookies are sent."
        case .email(let to, _, _): "An unsubscribe email is sent from your account to \(to)."
        case .webPage(let url): "This list only offers a web page. It opens in your browser, so \(url.host ?? "the list") will see your visit."
        }
    }
}
