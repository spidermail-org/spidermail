import Foundation
import Testing
@testable import SpiderIMAP

@Suite struct MIMEHeaderTests {
    @Test func decodesBase64AndQEncodedWords() {
        #expect(MIMEHeader.decode("=?UTF-8?B?w4VzYSBCasO2cms=?=") == "Åsa Björk")
        #expect(MIMEHeader.decode("=?UTF-8?Q?F=C3=B6rslag_f=C3=B6r_tryck?= =?UTF-8?B?IOKAkyB2Mg==?=") == "Förslag för tryck – v2")
        #expect(MIMEHeader.decode("=?ISO-8859-1?Q?Caf=E9?=") == "Café")
    }

    @Test func leavesPlainTextAndKeepsSpacesAroundWords() {
        #expect(MIMEHeader.decode("Invoice from Northwind") == "Invoice from Northwind")
        #expect(MIMEHeader.decode("Re: =?UTF-8?B?w4VzYQ==?= said hi") == "Re: Åsa said hi")
    }

    @Test func parsesRFC5322Dates() throws {
        // 2026-11-30 11:22:01 UTC
        let date = try #require(MIMEHeader.parseDate("Mon, 30 Nov 2026 16:52:01 +0530"))
        #expect(date.timeIntervalSince1970 == 1_796_037_721)
        #expect(MIMEHeader.parseDate("30 Nov 2026 11:22:01 +0000") == date)
        #expect(MIMEHeader.parseDate("Mon, 30 Nov 2026 11:22:01 +0000 (UTC)") == date)
        #expect(MIMEHeader.parseDate("not a date") == nil)
    }
}
