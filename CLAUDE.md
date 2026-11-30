# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is
spider-mail: a native macOS email client in Swift. Personal project. The wedge is privacy you can verify: open source, zero connections to anything but the user's mail provider, encrypted local store, in-app network ledger. Never add read receipts, telemetry, an account system, or cloud AI on by default. Plan: `docs/mvp-plan.md`; current phase findings: `docs/m0-findings.md`; competitor teardown: `research/bytemail-features.md`.

Currently in M0 (library spikes). There is no app target yet, only a SwiftPM package.

## Commands
```sh
swift build
swift test                                   # all suites (swift-testing)
swift test --filter MailStoreTests           # one suite
swift test --filter "MailStoreTests/wrongKeyCannotOpen"   # one test

docker compose -f dev/docker-compose.yml up -d   # local GreenMail: IMAP 3143, SMTP 3025, user alice@spider.test / alice
dev/seed-mail.sh                                  # send test messages into it (in-memory, lost on restart)
SPIDER_IMAP_HOST=127.0.0.1 SPIDER_IMAP_PORT=3143 SPIDER_IMAP_TLS=0 \
  SPIDER_IMAP_USER=alice@spider.test SPIDER_IMAP_PASS=alice swift run spider-spike [search terms]
SPIDER_GREENMAIL=1 swift test --filter SwiftMailGreenMailTests   # integration tests; skipped without the env var
python3 dev/make-mime-fixtures.py                                 # regenerate Tests/Fixtures/mime after editing cases
```

## Layout and architecture
- `SpiderPrivacy`: no I/O. `MailHTMLPipeline` (SwiftSoup) runs sanitise -> remove trackers -> gate remote content -> clean links, in that order; trackers stay removed even when remote content is allowed. `TrackerRules` has the host list and pixel heuristics; `LinkCleaner` strips tracking query params.
- `SpiderStore`: GRDB over SQLCipher. Whole DB file is encrypted with a raw 32-byte key (from Keychain in the app). FTS5 table `message_ft` is synchronized with `message`. Schema changes go through new `DatabaseMigrator` migrations, never edits to `v1`.
- Mail protocols and MIME come from **SwiftMail** (`IMAPServer`, `SMTPServer`, `EMLParser`), decided in M0. App code should go through our own facade, not SwiftMail types directly, so it can be forked or replaced.
- `SpiderIMAP`: M0 spike on swift-nio-imap's `IMAPCommands` layer; to be rewritten on SwiftMail in M1 (IMAPCommands has a fixed 8 KiB line limit). `MIMEHeader` holds RFC 2047 / 5322 helpers.
- `Tests/Fixtures/mime` + `SpiderMIMEEvalTests`: ugly-mail corpus every parser change must pass. SwiftMail leaves `message/rfc822` parts raw; re-parse their data to read forwarded mail.
- `SpiderSpike`: CLI that runs IMAP -> encrypted store -> search end to end.
- Planned sync model (M1+): local DB is the only read model for UI; server mutations go through a queued outbox with optimistic apply and rollback; all networking goes through one module so the network ledger cannot be bypassed.

## Gotchas
- Minimum is **macOS 15** because swift-nio-imap requires it.
- SwiftMail and swift-nio-imap are pinned by **commit**, not version: SwiftMail pins swift-nio-imap to a revision, and SwiftPM then refuses version requirements for both. When bumping SwiftMail, copy its swift-nio-imap revision into our Package.swift, and pin SwiftMail to the tag's commit (`git ls-remote ... 'refs/tags/X^{}'`), not the tag object.
- In test files, `Attachment` is ambiguous (Swift Testing vs SwiftMail); write `SwiftMail.Attachment`.
- `Vendor/GRDB` is a modified copy of GRDB 7.12.1 (SQLCipher enabled, tests removed). Don't add the upstream GRDB package; it would link system SQLite and conflict. Update steps are in `Vendor/GRDB/Package.swift`.
- NIO IMAP types: use their `String(_:)` initialisers (`String(capability)`, `String(internetMessageDate)`), not `String(describing:)`, which gives debug output.
- `Regex` is not `Sendable`; static regexes are marked `nonisolated(unsafe)` and must never be mutated.
- The tracker host list in `TrackerRules` is unverified (written from memory); validate it against real newsletters before relying on it by name.
- HTML test fixtures need valid structure: HTML5 parsing drops a bare `<td>` outside `<table>`, which can make an assertion pass for the wrong reason.
- Real credentials only via environment variables; never write them into files, tests or fixtures.
