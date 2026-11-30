import Testing
@testable import SpiderStore

@Suite struct MailClassifierTests {
    func c(_ from: String, _ subject: String, unsub: Bool = false, listID: String? = nil,
           precedence: String? = nil, auto: String? = nil) -> MailCategory {
        MailClassifier.classify(.init(fromAddress: from, subject: subject, listUnsubscribe: unsub,
                                      listID: listID, precedence: precedence, autoSubmitted: auto))
    }

    @Test func peopleArePrimary() {
        #expect(c("elin@northwind.example", "Q4 print run") == .primary)
        #expect(c("tomas.oliveira@ride.example", "Re: Saturday ride") == .primary)
        // A person mentioning an invoice is still a person.
        #expect(c("anna@studio.example", "Studio invoice #0142") == .primary)
    }

    @Test func automatedTransactionalIsUpdates() {
        #expect(c("no-reply@northwind.example", "482913 is your sign-in code") == .updates)
        #expect(c("receipts@shop.example", "Your receipt from Northwind") == .updates)
        #expect(c("billing@northwind.example", "Invoice overdue") == .updates)
        #expect(c("notifications@github.com", "[spider-mail] PR merged", unsub: true, listID: "<spider-mail.github.com>") == .updates)
        #expect(c("jira@acme.atlassian.net", "Ticket assigned", auto: "auto-generated") == .updates)
        // Transactional content beats a marketing-looking sender.
        #expect(c("shop@store.example", "Your order has shipped", unsub: true) == .updates)
    }

    @Test func marketingIsPromos() {
        #expect(c("news@papier.example", "The autumn issue", unsub: true) == .promos)
        #expect(c("deals@store.example", "48 hours only", unsub: true, precedence: "bulk") == .promos)
        #expect(c("hello@brand.example", "Meet our new collection", unsub: true) == .promos)
        #expect(c("campaign@sender.example", "Big news", unsub: true) == .promos)
        #expect(c("shop@store.example", "Order now and save 20%", unsub: true) == .promos)
    }

    @Test func listMailWithoutMarketingSignalsDefaultsSensibly() {
        // A plain discussion list from a person: list headers, no promo sender, no transactional words.
        #expect(c("anna@studio.example", "Weekly design crit notes", unsub: true, listID: "<crit.studio.example>") == .promos)
    }

    @Test func requestDetection() {
        #expect(MailClassifier.asksSomething(subject: "Proofs", newText: "Can you confirm by Thursday so we lock the slot?"))
        #expect(MailClassifier.asksSomething(subject: "Dinner Friday?", newText: ""))
        #expect(MailClassifier.asksSomething(subject: "Fonts", newText: "Please pick one of the two families."))
        #expect(!MailClassifier.asksSomething(subject: "Locked", newText: "Locked for Thursday 9:00. Courier picks up Wednesday."))
    }
}
