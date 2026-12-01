import Foundation
import SwiftMail

/// A file attached to a message, decoded from the stored raw source (no network).
public struct MailAttachment: Sendable, Equatable, Identifiable {
    /// Position in the message, stable for the same raw source.
    public var id: Int
    /// Safe to use as a file name: no path separators, no leading dot, never empty.
    public var filename: String
    public var mimeType: String
    public var data: Data

    public var size: Int { data.count }

    public init(id: Int, filename: String, mimeType: String, data: Data) {
        self.id = id; self.filename = filename; self.mimeType = mimeType; self.data = data
    }
}

public enum Attachments {
    /// The message's attachments, in order. Inline images referenced by `cid:` are not included
    /// (they render in the body); attached messages (message/rfc822) are, as .eml files.
    public static func extract(fromRaw raw: Data) -> [MailAttachment] {
        guard let message = try? EMLParser.parse(raw) else { return [] }
        var result: [MailAttachment] = []
        for part in message.attachments {
            guard let data = part.decodedData() ?? part.data else { continue }
            let type = part.contentType.components(separatedBy: ";").first?
                .trimmingCharacters(in: .whitespaces).lowercased() ?? "application/octet-stream"
            var name = safeFilename(part.filename ?? "", fallback: part.suggestedFilename)
            if type == "message/rfc822", !name.lowercased().hasSuffix(".eml") { name += ".eml" }
            result.append(MailAttachment(id: result.count, filename: name, mimeType: type, data: data))
        }
        return result
    }

    /// A sender controls the file name. Path separators, control characters and leading dots
    /// are removed so a name like "../../.zshrc" can only ever be a plain file name.
    public static func safeFilename(_ raw: String, fallback: String = "attachment") -> String {
        func clean(_ s: String) -> String {
            let replaced = s.unicodeScalars.map { scalar -> String in
                if CharacterSet.controlCharacters.contains(scalar) { return "" }
                if "/\\:".unicodeScalars.contains(scalar) { return "-" }
                return String(scalar)
            }.joined()
            var name = replaced.trimmingCharacters(in: .whitespacesAndNewlines)
            while name.hasPrefix(".") || name.hasPrefix("-") { name.removeFirst() }
            if name.count > 200 {
                let ext = (name as NSString).pathExtension
                let stem = (name as NSString).deletingPathExtension
                name = String(stem.prefix(ext.isEmpty || ext.count > 10 ? 200 : 199 - ext.count))
                    + (ext.isEmpty || ext.count > 10 ? "" : ".\(ext)")
            }
            return name
        }
        let primary = clean(raw)
        if !primary.isEmpty { return primary }
        let second = clean(fallback)
        return second.isEmpty ? "attachment" : second
    }

    /// What opening a file straight from a message could do, judged by its name: the extension
    /// decides which app macOS starts, whatever Content-Type the sender wrote.
    public enum Handling: Equatable, Sendable {
        /// Documents, pictures, archives: preview and open as usual.
        case ordinary
        /// Shown by a web engine (HTML, SVG, web archives) or just a pointer to an address
        /// (.webloc, .url): previewing or opening it contacts whatever it names, outside the
        /// network ledger. Save it first.
        case web
        /// Programs, scripts, installers, disk images, macro documents. Save it first.
        case runs
    }

    static let webExtensions: Set<String> = [
        "html", "htm", "xhtml", "xht", "shtml", "svg", "svgz", "mht", "mhtml", "webarchive", "webloc", "inetloc", "url",
        "fileloc", "webbookmark", "xml", "xsl", "xslt",
    ]
    static let runExtensions: Set<String> = [
        "app", "command", "terminal", "tool", "sh", "zsh", "bash", "csh", "ksh", "fish", "py", "pyc", "rb", "pl", "php", "js", "mjs",
        "scpt", "scptd", "applescript", "workflow", "action", "shortcut", "jar", "jnlp", "class", "pkg", "mpkg", "dmg", "iso", "img",
        "sparseimage", "exe", "bat", "cmd", "com", "msi", "vbs", "vbe", "jse", "wsf", "wsh", "ps1", "lnk", "scr", "pif", "hta", "cpl",
        "reg", "mobileconfig", "configprofile", "prefpane", "osax", "kext", "plugin", "bundle", "dylib", "docm", "dotm", "xlsm",
        "xltm", "xlam", "pptm", "potm", "ppam", "sldm", "alfredworkflow", "safariextz", "appex", "ipa", "apk", "deb", "rpm", "run",
    ]

    public static func handling(filename: String) -> Handling {
        // Trailing dots and spaces are ignored by the file system when it picks the type.
        let name = filename.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let ext = (name as NSString).pathExtension
        if runExtensions.contains(ext) { return .runs }
        if webExtensions.contains(ext) { return .web }
        return .ordinary
    }
}
