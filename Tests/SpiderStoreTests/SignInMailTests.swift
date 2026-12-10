import Testing
@testable import SpiderStore

@Suite struct SignInMailTests {
    @Test func sensitiveSubjects() {
        for s in ["482913 is your Northwind sign-in code", "Your verification code", "Reset your password", "Sign in to Linear",
                  "Your magic link", "Confirm your email address", "[GitHub] Please verify your device", "Dein Bestätigungscode",
                  "Security alert: new sign-in on Mac", "Your one-time passcode", "Code de vérification Apple"] {
            #expect(SignInMail.isSensitive(subject: s), "\(s)")
        }
        #expect(SignInMail.isSensitive(subject: "Welcome", snippet: "Your verification code is 482913. It expires in 10 minutes."))
        for s in ["Invoice November", "Saturday ride", "Re: Q4 print run", "Lunch on Friday?", "Your order has shipped", "Pull request #142 merged"] {
            #expect(!SignInMail.isSensitive(subject: s, snippet: "See you at 1200 on the 15th, invoice 4411."), "\(s)")
        }
    }

    @Test func extractsTheCode() {
        #expect(SignInMail.code(subject: "482913 is your Northwind sign-in code", text: "") == "482913")
        #expect(SignInMail.code(subject: "Your code", text: "Hi,\n\nYour verification code is 482 913.\nIt expires in 10 minutes.") == "482 913")
        #expect(SignInMail.code(subject: "Sign in", text: "Enter this code to continue: ABC-9X2") == "ABC-9X2")
        #expect(SignInMail.code(subject: "Your PIN", text: "Use PIN 0042 at the door.") == "0042")
    }

    @Test func notACode() {
        #expect(SignInMail.code(subject: "Invoice", text: "Invoice 4411 for 1,200 EUR is due on 15 December 2026.") == nil)   // no code word
        #expect(SignInMail.code(subject: "Zip code change", text: "Our office moved in 2026. Call 5551234567.") == nil)          // year; too long
        #expect(SignInMail.code(subject: "Codes", text: "Your backup codes: 111222 and 333444") == nil)                        // more than one
        #expect(SignInMail.code(subject: "Discount code", text: "Save 20% today, order #88213 shipped.") == nil)
    }
}

@Suite struct SignInMailBodyTests {
    @Test func theTextDecidesWhenTheSubjectSaysNothing() {
        #expect(SignInMail.isSensitive(subject: "Hello from Northwind", body: "Hi Dana,\n\nClick the button to sign in to your account. This link expires in 15 minutes."))
        #expect(SignInMail.isSensitive(subject: "Action needed", body: "We received a request to reset your password. If this was you, follow the link."))
        #expect(SignInMail.isSensitive(subject: "Northwind", body: "Your code is 482913."))
        #expect(SignInMail.isSensitive(subject: "Welcome", snippet: "Use this magic link to continue"))
        #expect(!SignInMail.isSensitive(subject: "Saturday ride", body: "Meet at 0900 at the bridge. Bring 20 EUR for lunch, the route is 62 km."))
        #expect(!SignInMail.isSensitive(subject: "Invoice November", body: "Invoice 4411 for 1,200 EUR is due on 15 December 2026."))
    }

    /// Reported by the owner: the signature's company name contains "code" and its address a
    /// postal code, which counted as a second candidate, so no code was offered.
    @Test func aCompanyNameOrPostalCodeInTheSignatureIsNotASecondCode() {
        let text = """
            Hi,

            Your OTP is *678968*. Please use this code to verify your account.

            This OTP is valid for 5 minutes. Do not share it with anyone.

            Ana Example
            +917000000000  ·  ana@faircode.example  ·  faircode.example
            Faircode Example Pvt Ltd, B4, Some Avenue, Kochi, Kerala 682020, India
            Faircode
            """
        #expect(SignInMail.code(subject: "OTP Verification", text: text) == "678968")
    }

    @Test func codeWordsAreWholeWords() {
        #expect(SignInMail.code(subject: "", text: "Shipping update: parcel 48213 leaves today") == nil)   // "pin" in "shipping"
        #expect(SignInMail.code(subject: "", text: "Your PIN: 4821") == "4821")
        #expect(SignInMail.code(subject: "", text: "Dein Sicherheitscode lautet 550123") == "550123")
    }
}
