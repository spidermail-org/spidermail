import AppKit
import SpiderSync

/// Writes attachments to disk only when the user opens or previews one, and only inside the
/// app's own temporary folder (in the sandbox container). Every file is marked as quarantined,
/// like a download, so Gatekeeper checks it before anything in it can run. The folder is emptied
/// at launch and at quit: decrypted copies must not outlive their use, since the mail store
/// itself is encrypted.
enum AttachmentFiles {
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Attachments", isDirectory: true)

    /// Writes one attachment to its own subfolder (keeps the original name, no clashes).
    static func write(_ attachment: MailAttachment) throws -> URL {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var url = folder.appendingPathComponent(attachment.filename, isDirectory: false)
        guard url.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try attachment.data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
            kLSQuarantineAgentNameKey as String: "Spider Mail",
        ]
        try url.setResourceValues(values)
        return url
    }

    /// Opens a file this type wrote in the app the system chooses for it. Local files only:
    /// links go through `BrowserHandoff`, which records them in the network ledger.
    static func open(_ url: URL) {
        guard url.isFileURL, url.standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path + "/") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Saves an attachment where the user chose in the save panel.
    static func save(_ attachment: MailAttachment, to url: URL) throws {
        try attachment.data.write(to: url, options: .atomic)
    }

    /// Removes one written copy with its folder (when its preview closes).
    static func remove(_ url: URL) {
        let folder = url.deletingLastPathComponent().standardizedFileURL
        guard folder.path.hasPrefix(directory.standardizedFileURL.path + "/") else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }
}
