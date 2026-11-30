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

## Spike 5: MIME body parser -> SwiftMail 1.18.0 (Cocoanetics, BSD-2-Clause). PASSES CORPUS (branch `spike/swiftmail`)
- Corpus: 15 hand-built ugly messages in `Tests/Fixtures/mime` (generator `dev/make-mime-fixtures.py`, expectations in `expectations.json`): no Content-Type, QP latin1 with soft breaks, windows-1252 8bit, base64 HTML, alternative+related with inline cid image, RFC 2231 UTF-8 and continued filenames, RFC 2047 filenames, LF-only, missing closing boundary, forwarded message/rfc822, Shift_JIS body + ISO-2022-JP subject, folded encoded subject, unquoted boundary with preamble/epilogue, mislabelled charset.
- SwiftMail's `EMLParser`: 47/48 checks raw. Only gap: forwarded `message/rfc822` parts stay raw (no `embeddedMessageInfo`); re-parsing the part's data fixes it (done in the test). All 15 pass with that.
- Other Swift MIME packages found (miximka/MimeParser, igorrendulic/MimeEmailParser) are small and unmaintained since 2020-2023. Not worth evaluating further.
- **Packaging catch:** SwiftMail pins swift-nio-imap to a commit (`14ad388`, 25 Sep 2026, 22 commits behind 0.5.0), so (a) we must depend on SwiftMail by revision too (SPM rejects a tagged version that has a revision-pinned dependency), and (b) our own swift-nio-imap dependency must use the same commit. Done on the branch; everything still builds and the IMAP spike still passes.
- It also pulls in swift-dotenv, swift-argument-parser and swift-testing 6.3.2 (for its CLI demos/tests). Resolves without conflicts; our tests still use the toolchain's Testing fine.

## New finding: IMAPCommands has a hard 8 KiB response-line limit
- `IMAPCommands` builds `IMAPClientHandler()` with the default `IMAPDefaults.lineLengthLimit` (8,192 bytes) and exposes no setting. SwiftMail's notes say single lines over that (e.g. BODYSTRUCTURE of a message with dozens of attachments) fail with PayloadTooLargeError.
- Options: drop to the `NIOIMAP` channel-handler layer (configurable limit), patch upstream, or use SwiftMail's IMAP layer, which already does this plus IDLE, CONDSTORE, Gmail extensions, re-auth and SMTP.

## Competitor noted
- henrikogaard/brev (MIT): "native, local-first mail client for macOS & iOS". Same positioning as ours, open source. Worth a proper look before M5.

## Decision (2026-11-30): SwiftMail for IMAP, SMTP and MIME (option A)
- Wrapped behind our own facade in M1 so it can be forked or replaced; the IMAPCommands-based `SpiderIMAP` spike code gets rewritten on top of SwiftMail then.
- Pinned by commit: SwiftMail 1.18.0 = `3b09f6e` (not the tag object `7f7e930`), swift-nio-imap = `14ad388` (SwiftMail's pin).

## Spike 6: SwiftMail IMAP + SMTP against GreenMail. PASSES
- `Tests/SpiderIntegrationTests` (skipped unless `SPIDER_GREENMAIL=1`).
- SMTP send -> IMAP fetch round trip: non-ASCII subject and sender name, HTML body, UTF-8 attachment filename and bytes all intact.
- IDLE: EXISTS event 0.28 s after sending, locally.
- Response buffer defaults to 1 MiB (`IMAPServer.defaultResponseBufferLimit`), so the 8 KiB IMAPCommands limit does not apply.
- Also available, not yet exercised: QRESYNC/CONDSTORE resync helpers, reconnect policy, named parallel connections, XOAUTH2 for IMAP and SMTP, APPEND for drafts, Outlook .msg parsing.
- Gmail: `fetchGmailAttributes` reads labels/thread IDs on named connections, but the README marks X-GM-EXT-1 as not implemented, so changing labels needs checking before we rely on it. My earlier "Gmail labels and threads" claim was too broad.

## Spike 7: HTML privacy pipeline on SwiftSoup 2.14.5 (MIT). DONE, replaces the regex scrubber
- `MailHTMLPipeline` in `SpiderPrivacy`: (1) sanitise: drop script/noscript/iframe/frame/object/embed/applet/base/template/audio/video, all `<link>`, `meta[http-equiv]`, comments, `on*` handlers, `javascript:`/`vbscript:`/non-image `data:` URLs (scheme matched with whitespace removed), unwrap `<form>`; (2) remove trackers from `img`/`input[type=image]`, `srcset`, `background=`, inline `style` and `<style>` CSS (`url()`, `@import`); (3) gate remaining remote content by moving it to `data-spider-blocked-*` attributes for "Load Images"; (4) clean link tracking parameters.
- `TrackerRules` holds the host list and size/visibility heuristics (host list still unverified).
- 15 pipeline tests, including the cases the regex version got wrong: `>` inside attributes, uppercase/unquoted attributes, images in comments, srcset/CSS/background trackers, malformed HTML.
- Speed: 453 KiB synthetic newsletter (2,000 rows) in 0.16 s release, 0.7 s debug.
- Known limits: CSS `url()` handling is still regex-based inside CSS text (fine for `url()`; `image-set()` and escaped URLs not handled). WebKit content rule lists must still block all network loads as the second layer.
- Test lesson: a bare `<td>` outside `<table>` is dropped by HTML5 parsing, which made one assertion pass for the wrong reason. Test fixtures need valid structure.

## Still open in M0 (M1 started 2026-11-30: SwiftMail-based sync engine in SpiderSync, see CLAUDE.md)
1. **Real providers** with an app password (see Spike 4 instructions), now through SwiftMail.
4. **Real providers**: run the spike against your own Gmail / iCloud / Fastmail with an app password. You do this yourself; credentials only go through environment variables:
   ```
   SPIDER_IMAP_HOST=imap.gmail.com SPIDER_IMAP_USER=you@gmail.com SPIDER_IMAP_PASS='app password' swift run spider-spike invoice
   ```
   (Port defaults to 993 with TLS.)
