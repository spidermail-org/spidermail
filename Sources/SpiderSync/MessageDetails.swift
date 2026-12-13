import Foundation

/// Who a message is from and to, read from its stored source, for the reader's details.
/// `read(fromRaw:)` is in ComposeFactory.swift, one of the few files that may parse with SwiftMail.
public struct MessageDetails: Equatable, Sendable {
    public var from: [MailAddress] = []
    public var to: [MailAddress] = []
    public var cc: [MailAddress] = []
    public var subject: String?
}
