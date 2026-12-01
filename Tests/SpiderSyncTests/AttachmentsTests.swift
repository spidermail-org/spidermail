import Foundation
import Testing
@testable import SpiderSync

@Suite struct AttachmentsTests {
    static let corpus = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/mime")

    func fixture(_ name: String) throws -> [MailAttachment] {
        Attachments.extract(fromRaw: try Data(contentsOf: Self.corpus.appendingPathComponent("\(name).eml")))
    }

    @Test func encodedFilenamesFromTheCorpus() throws {
        #expect(try fixture("06-rfc2231-utf8-filename").map(\.filename) == ["résumé.pdf"])
        #expect(try fixture("07-rfc2231-continuations").map(\.filename) == ["Q4 print run proofs – v3.pdf"])
        #expect(try fixture("08-rfc2047-encoded-filename").map(\.filename) == ["Förslag.pdf"])
        let pdf = try fixture("06-rfc2231-utf8-filename")[0]
        #expect(pdf.mimeType == "application/pdf")
        #expect(pdf.size > 0)
    }

    @Test func inlineImagesAreNotAttachments() throws {
        #expect(try fixture("05-alternative-with-related-inline-image").isEmpty)
        #expect(try fixture("01-no-content-type").isEmpty)
    }

    @Test func forwardedMessageIsAnEmlFile() throws {
        let files = try fixture("11-forwarded-message-rfc822")
        let eml = try #require(files.first { $0.mimeType == "message/rfc822" })
        #expect(eml.filename.hasSuffix(".eml"))
        #expect(String(decoding: eml.data, as: UTF8.self).contains("Subject:"))
    }

    @Test func decodesBase64Content() {
        let raw = """
        From: a@example.com\r
        Subject: data\r
        MIME-Version: 1.0\r
        Content-Type: multipart/mixed; boundary="b"\r
        \r
        --b\r
        Content-Type: text/plain\r
        \r
        Body\r
        --b\r
        Content-Type: text/plain; name="notes.txt"\r
        Content-Disposition: attachment; filename="notes.txt"\r
        Content-Transfer-Encoding: base64\r
        \r
        aGVsbG8gYXR0YWNobWVudA==\r
        --b--\r

        """
        let files = Attachments.extract(fromRaw: Data(raw.utf8))
        #expect(files.map(\.filename) == ["notes.txt"])
        #expect(String(decoding: files[0].data, as: UTF8.self) == "hello attachment")
    }

    @Test func hostileNamesBecomePlainNames() {
        #expect(Attachments.safeFilename("../../.zshrc") == "..-..-.zshrc".drop { $0 == "." || $0 == "-" }.description)
        #expect(!Attachments.safeFilename("../../.zshrc").contains("/"))
        #expect(!Attachments.safeFilename("../../.zshrc").hasPrefix("."))
        #expect(Attachments.safeFilename("a/b\\c:d.pdf") == "a-b-c-d.pdf")
        #expect(Attachments.safeFilename("in\u{0}voice\n.pdf") == "invoice.pdf")
        #expect(Attachments.safeFilename("   ") == "attachment")
        #expect(Attachments.safeFilename("", fallback: "part_2.pdf") == "part_2.pdf")
        let long = Attachments.safeFilename(String(repeating: "x", count: 500) + ".pdf")
        #expect(long.count == 200 && long.hasSuffix(".pdf"))
    }
}

@Suite struct AttachmentHandlingTests {
    @Test func namesDecideNotTheSendersContentType() {
        for name in ["invoice.pdf", "photo.JPG", "notes.txt", "sheet.xlsx", "archive.zip", "talk.key", "message.eml", "event.ics"] {
            #expect(Attachments.handling(filename: name) == .ordinary, "\(name)")
        }
        for name in ["page.html", "logo.SVG", "Open me.webloc", "site.url", "saved.webarchive", "share.inetloc", "feed.xml"] {
            #expect(Attachments.handling(filename: name) == .web, "\(name)")
        }
        for name in ["Invoice.pdf.command", "setup.pkg", "tool.app", "run.sh", "macro.docm", "payload.dmg", "a.EXE", "x.scpt", "trailing.command. "] {
            #expect(Attachments.handling(filename: name) == .runs, "\(name)")
        }
    }
}
