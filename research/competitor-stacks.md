# How competitors build the mail layer (checked 2026-11-30)

Verified = read from source code or the vendor's own site this session. Anything else is marked unknown.

| App | Source | IMAP/SMTP | Provider APIs | MIME | Local store | Encrypted at rest |
|---|---|---|---|---|---|---|
| bytemail | Closed | Own or unknown library; talks IMAP/SMTP directly (site) | Microsoft without IMAP (changelog "Microsoft 365 and Outlook.com without IMAP"), Fastmail JMAP with API token | Unknown | SQLite in app container (privacy page) | No, relies on FileVault (privacy page) |
| brev (henrikogaard/brev, MIT, created 2026-08-28, 13 stars, one author) | Open | Own, on Apple's Network framework, no mail library. IMAP/SMTP files about 18k lines | Separate Gmail API backend, JMAP package | Own (`IMAPMessageBodyParser`) | Raw `SQLite3` | No: only `FileProtectionType.completeUntilFirstUserAuthentication`, which as far as I know only takes effect on iOS |
| vmail (seongilp/vmail) | Open | Own, on Network framework, about 10k lines total incl. MIME and SMTP | None | Own (`MIMEParser.swift`) | n/a | n/a |
| Mimestream | Closed | None, Gmail only | "Direct through the Gmail API" (per bytemail's comparison page, second-hand) | n/a | Unknown | Unknown |
| Spark, Airmail, Canary, Superhuman | Closed | Unknown. Not installed on this Mac, so bundles could not be inspected | | | | |

## What this means for spider-mail
1. The serious native clients write their own IMAP layer. None of the inspected ones uses SwiftMail or swift-nio-imap. That is a large, ongoing cost: brev's IMAP/SMTP alone is about 18k lines, and the whole app is about 455k lines of Swift in about 3 months by one person.
2. Mature clients add provider-native APIs on top of IMAP: Gmail API (brev, Mimestream) and Microsoft without IMAP plus JMAP (bytemail). IMAP is the baseline, not the ceiling.
3. **No one inspected encrypts the local store.** bytemail and brev both rely on FileVault. Our SQLCipher store remains a real differentiator.
4. brev already does "verifiable privacy": banned analytics imports checked by `scripts/privacy-audit.sh` and a documented list of external lookups. Our live in-app network ledger goes further, but brev is the closest competitor on positioning. We should also add a CI check for banned imports.
