import Foundation
import SpiderPrivacy
import SwiftMail

/// Builds new messages, replies and forwards. Replies and forwards are made from the
/// original's raw source (kept in the encrypted store), so recipients, threading headers
/// and quoted text come from the message itself.
public enum ComposeFactory {
    public enum Kind: String, Sendable, Codable { case reply, replyAll, forward }

    public static func new(from me: MailAddress, signature: String? = nil) -> OutgoingMessage {
        OutgoingMessage(from: me, text: signatureBlock(signature))
    }

    /// True for a new message nobody wrote anything in: no recipient, no subject, no attachment,
    /// not a reply, and no text beyond the signature it started with. Such a draft is not worth
    /// keeping when its window closes. A reply or forward is never blank: it has content already.
    public static func isBlank(_ message: OutgoingMessage, signature: String?) -> Bool {
        guard message.to.isEmpty, message.cc.isEmpty, message.bcc.isEmpty, message.attachments.isEmpty,
              message.inReplyTo == nil,
              message.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text == signatureBlock(signature).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The signature under the space you type in, separated by the standard "-- " line
    /// (RFC 3676 4.3), which mail clients recognise and can fold away. Empty when there is none.
    public static func signatureBlock(_ signature: String?) -> String {
        guard let text = signature?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return "" }
        return "\n\n-- \n" + text
    }

    /// Replies and forwards: you type at the top, then your signature, then the quoted message.
    public static func make(_ kind: Kind, original raw: Data, me: MailAddress, signature: String? = nil) throws -> OutgoingMessage {
        var message = try make(kind, original: raw, me: me)
        message.text = signatureBlock(signature) + message.text
        return message
    }

    /// Replies and forwards for an account with several addresses (`identities`: the account's
    /// own address first, then its aliases). The reply goes from the address the original was
    /// sent to, and none of your own addresses end up among the recipients.
    public static func make(_ kind: Kind, original raw: Data, identities: [MailAddress], signature: String? = nil) throws -> OutgoingMessage {
        guard let primary = identities.first else { throw CocoaError(.coderInvalidValue) }
        let header = try EMLParser.parse(raw).header
        // The address it was sent To wins over one that was only copied.
        let to = addresses(header.toAddresses), copied = addresses(header.ccAddresses)
        // If one of my addresses wrote the original, the reply continues from that address (and
        // goes to the people it was sent to, not to me).
        let author = addresses(header.fromAddresses).first
        let me = identities.first { identity in author.map { same($0, identity) } ?? false }
            ?? identities.first { identity in to.contains { same($0, identity) } }
            ?? identities.first { identity in copied.contains { same($0, identity) } } ?? primary
        var message = try make(kind, original: raw, me: me, signature: signature)
        let others = identities.filter { !same($0, me) }
        let keptTo = unique(message.to, excluding: others), keptCc = unique(message.cc, excluding: others + keptTo)
        if !(keptTo.isEmpty && keptCc.isEmpty) { message.to = keptTo; message.cc = keptCc }   // a note to yourself keeps its recipient
        return message
    }

    static func make(_ kind: Kind, original raw: Data, me: MailAddress) throws -> OutgoingMessage {
        let original = try EMLParser.parse(raw)
        let h = original.header
        let originalID = h.messageId.map { "\($0)" }
        let body = original.textBody ?? original.htmlBody.flatMap { try? MailHTMLPipeline.plainText(fromHTML: $0) } ?? ""
        let fromList = addresses(h.fromAddresses)
        let sender = fromList.first

        switch kind {
        case .reply, .replyAll:
            let iAmTheSender = sender.map { same($0, me) } ?? false
            // Reply-To wins; replying to my own message goes to its original recipients.
            var to = iAmTheSender ? addresses(h.toAddresses) : (addresses(h.replyToAddresses).nonEmpty ?? fromList)
            var cc: [MailAddress] = []
            if kind == .replyAll {
                to += addresses(h.toAddresses)
                cc = addresses(h.ccAddresses)
            }
            to = unique(to, excluding: [me])
            cc = unique(cc, excluding: [me] + to)
            // A note to self (I sent it, only to me): reply to myself rather than to nobody.
            if to.isEmpty, cc.isEmpty { to = iAmTheSender ? [me] : fromList }
            return OutgoingMessage(
                from: me, to: to, cc: cc,
                subject: prefixed("Re:", h.subject ?? ""),
                text: "\n\n" + quote(body, from: sender, date: h.date),
                inReplyTo: originalID,
                references: ((h.references ?? []).map { "\($0)" } + [originalID].compactMap { $0 }).uniqued()
            )

        case .forward:
            var header = "---------- Forwarded message ----------\n"
            if let sender { header += "From: \(sender.display)\n" }
            if let date = h.date { header += "Date: \(date.formatted(date: .complete, time: .shortened))\n" }
            header += "Subject: \(h.subject ?? "")\n"
            let to = addresses(h.toAddresses)
            if !to.isEmpty { header += "To: \(MailAddress.formatList(to))\n" }
            let attachments: [OutgoingAttachment] = original.attachments.compactMap { part in
                guard let data = part.decodedData() else { return nil }
                let isMessage = part.contentType.lowercased() == "message/rfc822"
                let name = part.filename ?? (isMessage ? "forwarded.eml" : part.suggestedFilename)
                return OutgoingAttachment(filename: name, mimeType: part.contentType, data: data)
            }
            return OutgoingMessage(
                from: me,
                subject: prefixed("Fwd:", h.subject ?? ""),
                text: "\n\n" + header + "\n" + body,
                attachments: attachments,
                references: [originalID].compactMap { $0 }
            )
        }
    }

    /// A draft saved on the server by another device (or another client), made editable here:
    /// recipients including Bcc, subject, text, attachments and threading headers. Sent as `me`.
    /// A draft with only HTML comes back as its plain text (compose is plain text).
    public static func fromDraft(raw: Data, me: MailAddress) throws -> OutgoingMessage {
        let draft = try EMLParser.parse(raw)
        let h = draft.header
        let text = draft.textBody ?? draft.htmlBody.flatMap { try? MailHTMLPipeline.plainText(fromHTML: $0) } ?? ""
        let files = Attachments.extract(fromRaw: raw).map {
            OutgoingAttachment(filename: $0.filename, mimeType: $0.mimeType, data: $0.data)
        }
        return OutgoingMessage(
            from: me, to: addresses(h.toAddresses), cc: addresses(h.ccAddresses), bcc: addresses(h.bccAddresses),
            subject: h.subject ?? "", text: text.trimmingCharacters(in: .newlines), attachments: files,
            inReplyTo: h.inReplyTo.map { "\($0)" }, references: (h.references ?? []).map { "\($0)" }
        )
    }

    /// "Re: Hello" stays "Re: Hello"; "RE: Hello" and "Aw: Hello" are not doubled either.
    static func prefixed(_ prefix: String, _ subject: String) -> String {
        let trimmed = subject.trimmingCharacters(in: .whitespaces)
        let known = prefix == "Re:" ? ["re:", "aw:", "sv:", "antw:"] : ["fwd:", "fw:", "wg:"]
        if known.contains(where: { trimmed.lowercased().hasPrefix($0) }) { return trimmed }
        return trimmed.isEmpty ? prefix : "\(prefix) \(trimmed)"
    }

    static func quote(_ text: String, from sender: MailAddress?, date: Date?) -> String {
        let who = sender?.name ?? sender?.address ?? "Someone"
        let when = date.map { "On \($0.formatted(date: .abbreviated, time: .shortened)), " } ?? ""
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? ">" : "> \($0)" }
        return "\(when)\(who) wrote:\n" + lines.joined(separator: "\n")
    }

    static func addresses(_ entries: [AddressListEntry]) -> [MailAddress] {
        entries.flatMap { entry -> [MailAddress] in
            switch entry {
            case .mailbox(let a): [MailAddress(name: a.name, address: a.address)]
            case .group(_, let members): members.map { MailAddress(name: $0.name, address: $0.address) }
            case .invalid: []
            }
        }
    }

    static func same(_ a: MailAddress, _ b: MailAddress) -> Bool {
        a.address.caseInsensitiveCompare(b.address) == .orderedSame
    }

    static func unique(_ list: [MailAddress], excluding: [MailAddress]) -> [MailAddress] {
        var seen = Set(excluding.map { $0.address.lowercased() })
        return list.filter { seen.insert($0.address.lowercased()).inserted }
    }
}

extension Array {
    var nonEmpty: Self? { isEmpty ? nil : self }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

extension MessageDetails {
    public static func read(fromRaw raw: Data) -> MessageDetails? {
        guard let header = try? EMLParser.parse(raw).header else { return nil }
        return MessageDetails(from: ComposeFactory.addresses(header.fromAddresses),
                              to: ComposeFactory.addresses(header.toAddresses),
                              cc: ComposeFactory.addresses(header.ccAddresses),
                              subject: header.subject)
    }
}
