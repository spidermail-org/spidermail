import Foundation

/// A `mailto:` link (RFC 6068) turned into the start of a message.
public enum MailtoLink {
    public static func message(from url: URL, me: MailAddress, signature: String? = nil) -> OutgoingMessage? {
        guard url.scheme?.lowercased() == "mailto" else { return nil }
        // mailto:a@x,b@y?subject=..&cc=..&body=..  (URLComponents keeps the path percent-encoded)
        guard let components = URLComponents(string: url.absoluteString) else { return nil }
        var message = ComposeFactory.new(from: me, signature: signature)
        var to = (components.percentEncodedPath.removingPercentEncoding ?? components.path)
        var body = ""
        for item in components.queryItems ?? [] {
            let value = (item.value ?? "")
            switch item.name.lowercased() {
            case "to": to += (to.isEmpty ? "" : ",") + value
            case "cc": message.cc += MailAddress.parseList(value)
            // No "bcc": a link must not add a recipient the To and Cc lines do not show.
            case "subject": message.subject = String(value.prefix(998)).replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            case "body": body = value.replacingOccurrences(of: "\r\n", with: "\n")
            default: break  // other headers in a link are ignored: a web page must not set them
            }
        }
        message.to = MailAddress.parseList(to)
        message.text = body + message.text
        return message
    }
}
