import Testing
@testable import SpiderSync

@Suite struct QuotedTextTests {
    @Test func gmailStyleAttribution() {
        let s = QuotedText.split("Thursday works.\n\nOn Mon, 30 Nov 2026 at 9:41, Elin <elin@x.example> wrote:\n> Can you make Thursday?\n> Thanks")
        #expect(s.body == "Thursday works.")
        #expect(s.quoted?.hasPrefix("On Mon, 30 Nov") == true)
    }

    @Test func wrappedAttributionAndOtherLanguages() {
        #expect(QuotedText.split("Ja.\n\nOn Mon, 30 Nov 2026 at 9:41, Elin Lindqvist <elin@x.example>\nwrote:\n> Frage").body == "Ja.")
        #expect(QuotedText.split("Ja.\n\nAm 30.11.2026 um 09:41 schrieb Elin <e@x.de>:\n> Frage").body == "Ja.")
        #expect(QuotedText.split("Oui.\n\nLe lun. 30 nov. 2026 à 09:41, Elin <e@x.fr> a écrit :\n> Question").body == "Oui.")
    }

    @Test func outlookHeaderBlock() {
        let s = QuotedText.split("Approved.\n\nFrom: Elin Lindqvist\nSent: Monday, 30 November 2026 09:41\nTo: Alice\nSubject: Proofs\n\nHere they are.")
        #expect(s.body == "Approved.")
        #expect(s.quoted?.contains("Here they are.") == true)
    }

    @Test func fromInProseIsNotAQuote() {
        let text = "Thanks!\nFrom: the team at Papier, with love.\nSee you."
        #expect(QuotedText.split(text) == .init(body: text, quoted: nil))
    }

    @Test func bottomQuoteWithoutAttribution() {
        #expect(QuotedText.split("Sounds good\n\n> earlier\n> text").body == "Sounds good")
    }

    @Test func inlineRepliesAreKeptWhole() {
        // Interleaved answers: the ">" lines do not run to the end, so nothing is folded.
        let text = "> Can you do Thursday?\nYes.\n> And the cyan?\nFixed."
        #expect(QuotedText.split(text).quoted == nil)
    }

    @Test func forwardsAreNeverFolded() {
        let text = "FYI\n\n---------- Forwarded message ---------\nFrom: Elin\nSubject: Proofs\nSent: today\n\nBody"
        #expect(QuotedText.split(text).quoted == nil)
    }

    @Test func previewLeavesOutQuotedHistory() {
        let preview = AccountSyncer.snippet(text: "Locked for Thursday.\n\nOn Mon, Alice <a@x> wrote:\n> Approved", html: nil)
        #expect(preview == "Locked for Thursday.")
    }

    @Test func topQuoteOnlyShowsEverything() {
        let text = "On Mon, Elin wrote:\n> just the quote"
        #expect(QuotedText.split(text).body == text)
    }
}
