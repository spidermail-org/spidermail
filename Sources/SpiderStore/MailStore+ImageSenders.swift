import Foundation
import GRDB

/// Senders whose remote images load without asking ("Always Load Images from ..."), by
/// lowercased address. Whether a given message may use it is decided by the caller, which must
/// check the sender is authenticated (`SenderVerification`); this table only records the choice.
extension MailStore {
    static func registerImageSenderMigration(_ m: inout DatabaseMigrator) {
        m.registerMigration("v12-image-senders") { db in
            try db.create(table: "image_sender") { t in
                t.primaryKey("address", .text)
                t.column("addedAt", .datetime).notNull()
            }
        }
    }

    public func allowImages(from address: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO image_sender (address, addedAt) VALUES (?, ?)",
                           arguments: [address.lowercased(), Date()])
        }
    }

    public func stopImages(from address: String) throws {
        try dbQueue.write { db in try db.execute(sql: "DELETE FROM image_sender WHERE address = ?", arguments: [address.lowercased()]) }
    }

    public func imagesAllowed(from address: String) throws -> Bool {
        try dbQueue.read { db in
            try Bool.fetchOne(db, sql: "SELECT 1 FROM image_sender WHERE address = ?", arguments: [address.lowercased()]) ?? false
        }
    }

    public func imageSenders() throws -> [String] {
        try dbQueue.read { db in try String.fetchAll(db, sql: "SELECT address FROM image_sender ORDER BY address") }
    }
}
