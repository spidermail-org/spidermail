import Foundation

/// Recognises mail that lets someone into an account: one-time codes, sign-in ("magic") links
/// and password resets. Used to offer "Copy code" in the reader and, more importantly, to keep
/// such mail away from AI agents: an agent that can read a login code can be talked into taking
/// over the account it belongs to.
public enum SignInMail {
    static let subjectPhrases = [
        "verification code", "security code", "login code", "log-in code", "sign-in code", "sign in code", "signin code",
        "one-time", "one time pass", "otp", "passcode", "access code", "confirmation code", "authentication code", "2fa", "two-factor",
        "two factor", "is your code", "your code", "magic link", "sign-in link", "sign in link", "login link", "log in to", "sign in to",
        "reset your password", "password reset", "reset password", "forgot your password", "change your password", "set your password",
        "verify your email", "verify your device", "verify your identity", "confirm your email", "verify your account", "confirm your account", "recovery code", "backup code",
        "new sign-in", "new login", "security alert",
        // de, fr, es
        "bestätigungscode", "sicherheitscode", "passwort zurücksetzen", "code de vérification", "réinitialis", "código de verificación",
        "restablecer", "contraseña",
    ]

    /// Phrases that mark sign-in mail when they appear in the text, whatever the subject says
    /// ("Hello from Northwind" with a reset link inside).
    static let bodyPhrases = [
        "verification code", "security code", "login code", "log-in code", "sign-in code", "sign in code", "authentication code",
        "confirmation code", "access code", "one-time", "one time pass", "passcode", "recovery code", "backup code",
        "magic link", "sign-in link", "sign in link", "login link", "log-in link",
        "reset your password", "password reset", "reset password", "choose a new password", "set your password", "set a new password",
        "create a new password", "temporary password", "forgot your password",
        "verify your email", "confirm your email", "verify your account", "confirm your account", "verify your device", "verify your identity",
        "click here to sign in", "click to sign in", "link to sign in", "link to log in", "button to sign in", "button to log in",
        "two-factor", "2fa code", "bestätigungscode", "sicherheitscode", "passwort zurücksetzen", "code de vérification",
        "réinitialiser votre mot de passe", "código de verificación", "restablecer tu contraseña", "restablecer su contraseña",
    ]

    /// True for mail that should never be shown to an agent. Errs on the side of hiding.
    /// `body` is the message text when it is downloaded: list views know only the subject and the
    /// preview, so anything that hands text to an agent must ask again with the body.
    public static func isSensitive(subject: String, snippet: String = "", body: String = "") -> Bool {
        let s = subject.lowercased()
        if subjectPhrases.contains(where: { s.contains($0) }) { return true }
        // "482913 is your Northwind code", "Your code: 482913".
        if code(in: subject) != nil, s.contains("code") || s.contains("código") || s.contains("pin") { return true }
        for text in [snippet, String(body.prefix(4000))] where !text.isEmpty {
            let t = text.lowercased()
            if bodyPhrases.contains(where: { t.contains($0) }) { return true }
            if code(in: text) != nil { return true }
        }
        return false
    }

    // NSRegularExpression: Swift Regex has no lookbehind.
    static let codePattern = try! NSRegularExpression(
        pattern: #"(?<![\d\p{L}#/.,:-])(\d{3}[ -]\d{3}|\d{4,8}|[A-Z0-9]{3}-[A-Z0-9]{3})(?![\d\p{L}/%]|[.,]\d)"#)
    static let codeWords = ["code", "codes", "passcode", "otp", "pin", "one-time", "verification", "código", "bestätigungscode",
                            "sicherheitscode", "vérification"]
    /// The code words as whole words. A plain substring test is wrong here: "pin" is in
    /// "shipping", and "code" is in a company name ("Faircode"), which made the postal code in a
    /// signature count as a second candidate, so the real code was not offered.
    static let codeWordPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\d])("# + codeWords.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + #")(?![\p{L}\d])"#,
        options: [.caseInsensitive])
    static func hasCodeWord(_ text: some StringProtocol) -> Bool {
        let s = String(text)
        return codeWordPattern.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    /// The one-time code in a sign-in message, if there is exactly one plausible candidate near a
    /// word like "code". Years, amounts and phone numbers are not codes.
    public static func code(subject: String, text: String) -> String? {
        code(in: subject) ?? code(in: String(text.prefix(1500)))
    }

    static func code(in text: String) -> String? {
        guard hasCodeWord(text) else { return nil }
        var found: [String] = []
        let ns = text as NSString
        for match in codePattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let sub = text[range]
            let value = String(sub)
            let digits = value.filter(\.isNumber)
            // A bare 4-digit number that looks like a year is not a code.
            if value.count == 4, let n = Int(value), (1990...2100).contains(n) { continue }
            if digits.isEmpty && !value.contains("-") { continue }
            // The code must be close to a code word (same line or within 80 characters).
            let start = text.distance(from: text.startIndex, to: sub.startIndex)
            let from = text.index(text.startIndex, offsetBy: max(0, start - 80))
            let to = text.index(sub.endIndex, offsetBy: min(80, text.distance(from: sub.endIndex, to: text.endIndex)))
            if hasCodeWord(text[from..<to]), !found.contains(value) { found.append(value) }
        }
        return found.count == 1 ? found[0] : nil
    }
}
