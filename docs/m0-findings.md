# M0 findings (started 2026-11-30)

## Decisions taken (provisional, change if you disagree)
- Licence GPL-3.0, Sparkle with auto-check off. Not yet written into the repo (no LICENSE file yet).
- Sign-in (decided with the user): Microsoft OAuth is required in the MVP for Outlook; app passwords for iCloud, Yahoo, Fastmail and Gmail; Google sign-in (testing mode) in the beta. See docs/mvp-plan.md.
- **Minimum macOS 15**, not 14. swift-nio-imap 0.5.0 declares `.macOS(.v15)`. bytemail supports 14; we lose Sonoma users. Acceptable for an MVP.

## Spike 1: IMAP library -> swift-nio-imap 0.5.0, `IMAPCommands` module. CHOSEN
- Apple-maintained, async/await API (`IMAPConnection.withConnection`, `send`, `sendIdle`, `append`), Swift 6 concurrency friendly.
- Works end to end against GreenMail: LOGIN, CAPABILITY, LIST, EXAMINE, FETCH (UID + ENVELOPE) for 4 messages in ~0.23 s locally.
- Gaps we own: no SMTP, no MIME body parsing, no OAuth helper (XOAUTH2 must be built via `sendAuthenticate`), no sync engine.
- Not yet tested: TLS on 993 against a real provider, IDLE, large mailboxes, Gmail extensions (X-GM-LABELS, X-GM-THRID are in the grammar).

## Spike 2: encrypted store -> vendored GRDB 7.12.1 + SQLCipher 4.20.0. CHOSEN
- GRDB has no SQLCipher option through SwiftPM; upstream says to fork. Vendored at `Vendor/GRDB` with the upstream "GRDB+SQLCipher" edits, tests/docs stripped (22 MB -> 5.5 MB). Update procedure is in its Package.swift header.
- SQLCipher comes as a prebuilt xcframework from sqlcipher/SQLCipher.swift (binary target, checksum-pinned by SwiftPM).
- Raw 256-bit key (`PRAGMA key = "x'..'"`), no PBKDF2 since the key is random, to live in Keychain.
- Verified by tests: no `SQLite format 3` header, subject text not findable in the file, wrong key fails to open.
- FTS5 with external-content sync works; prefix search "invo" -> "Invoice"; unicode ("förslag") works with unicode61 tokenizer.

## Spike 3: privacy pipeline (pure Swift, no deps)
- `LinkCleaner`: strips utm_*, fbclid, gclid, mc_eid, _hsenc and ~25 others; keeps all other params and fragments.
- `TrackerScrubber`: removes `<img>` that are known tracker hosts, <=2px, or hidden. Regex-based on purpose for the spike.
- **Open:** replace regex with a real HTML parser before shipping. Candidates to evaluate: SwiftSoup (MIT, pure Swift), or WebKit DOM in a no-JS offscreen WKWebView. Seed tracker host list was written from memory and is unverified; validate against real newsletters.

## Spike 4: headers
- RFC 2047 encoded-word decoding (B and Q, any IANA charset, adjacent-word whitespace rule) and RFC 5322 date parsing in `MIMEHeader`. Bug found by the spike: `String(describing:)` on NIO types gives debug output; use their `String(_:)` initialisers.

## Still open in M0
1. **SMTP**: no library chosen. Options: write a small SMTP client on SwiftNIO (+NIOSSL), or evaluate existing packages. SMTP is a small protocol; own client is likely the right call.
2. **MIME body parser** (multipart, transfer encodings, charsets, attachments): evaluate existing Swift packages vs writing our own; needs an ugly-mail fixture corpus either way.
3. **HTML parser** for the privacy pipeline (see Spike 3).
4. **Real providers**: run the spike against your own Gmail / iCloud / Fastmail with an app password. You do this yourself; credentials only go through environment variables:
   ```
   SPIDER_IMAP_HOST=imap.gmail.com SPIDER_IMAP_USER=you@gmail.com SPIDER_IMAP_PASS='app password' swift run spider-spike invoice
   ```
   (Port defaults to 993 with TLS.)
