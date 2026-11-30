# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is
spider-mail: a native macOS email client in Swift. Personal project. The wedge is privacy you can verify: open source, zero connections to anything but the user's mail provider, encrypted local store, in-app network ledger. Never add read receipts, telemetry, an account system, or cloud AI on by default. Plan: `docs/mvp-plan.md`; phase findings: `docs/m0-findings.md`; competitor research: `research/`.

Currently in M1 (read-only client). Sync engine exists; there is no app (UI) target yet, only a SwiftPM package.

## Commands
```sh
swift build
swift test                                   # all offline suites (swift-testing)
swift test --filter AccountSyncerTests       # one suite
swift test --filter "MailStoreTests/wrongKeyCannotOpen"   # one test

docker compose -f dev/docker-compose.yml up -d   # local GreenMail: IMAP 3143, SMTP 3025, user alice@spider.test / alice
dev/seed-mail.sh                                  # send test messages into it (in-memory, lost on restart)
SPIDER_GREENMAIL=1 swift test --filter GreenMailTests   # integration suites; skipped without the env var
python3 dev/make-mime-fixtures.py                       # regenerate Tests/Fixtures/mime after editing cases

# Sync CLI: one folder into a throwaway encrypted store (deleted at exit), with a report.
SPIDER_IMAP_HOST=127.0.0.1 SPIDER_IMAP_PORT=3143 SPIDER_IMAP_SECURITY=plain \
  SPIDER_IMAP_USER=alice@spider.test SPIDER_IMAP_PASS=alice swift run spider-spike [search terms]
# Real account: SPIDER_IMAP_HOST=imap.gmail.com SPIDER_IMAP_USER=... SPIDER_IMAP_PASS='app password' (TLS 993 default).
# Options: SPIDER_FOLDER, SPIDER_WINDOW, SPIDER_BODIES, SPIDER_IMAP_SECURITY=tls|starttls|plain.
```

## Layout and architecture
- `SpiderSync`: `IMAPSession` is **our** facade (our own `RemoteFolder`/`RemoteHeader`/`FolderStatus` types). `SwiftMailIMAPSession` is the only adapter that touches SwiftMail's IMAP types; nothing else should. `AccountSyncer` (actor, one per account) writes the store: folder list with roles, per-folder sync (UIDVALIDITY reset -> reconcile flags and deletions for the UID window we hold via one flags fetch -> fetch UIDs above our highest, or the newest `initialWindow` on first sync), and on-demand bodies.
- Bodies: fetched with BODY.PEEK (must never set \Seen), stored raw in `message_body`, parsed with SwiftMail's `EMLParser`, HTML stored **after** `MailHTMLPipeline` with remote content blocked. "Load Images" re-renders from the stored raw via `AccountSyncer.render(..., allowRemoteContent: true)`, no network.
- `SpiderPrivacy`: no I/O. `MailHTMLPipeline` (SwiftSoup) runs sanitise -> remove trackers -> gate remote content -> clean links, in that order; trackers stay removed even when remote content is allowed. `TrackerRules` has the host list and pixel heuristics; `LinkCleaner` strips tracking query params.
- `SpiderStore`: GRDB over SQLCipher; the whole file is encrypted with a raw 32-byte key (Keychain in the app). `message_ft` (FTS5) is synchronized with `message` (subject, from, snippet; snippet is filled when a body is downloaded). Migrations: `v1`, `v2-sync` (folder table with sync checkpoints, flag columns, `message_body` with cascade delete). Add new migrations; never edit existing ones.
- `Tests/Fixtures/mime` + `SpiderMIMEEvalTests`: ugly-mail corpus every parser change must pass. SwiftMail leaves `message/rfc822` parts raw; re-parse their data to read forwarded mail.
- Sync logic is tested against `FakeIMAPSession` (Tests/SpiderSyncTests), an in-memory server that can deliver, flag, expunge and renumber. Add a fake-server test for every sync rule.
- Still to build in M1: IDLE loop, CONDSTORE/QRESYNC fast path, the SwiftUI app target and reader view. Later: outbox for local mutations (optimistic apply + rollback); all networking through one module so the network ledger cannot be bypassed.

## Gotchas
- Minimum is **macOS 15** because SwiftMail / swift-nio-imap require it.
- SwiftMail is pinned by **commit** (it pins swift-nio-imap by revision, so SwiftPM rejects a version requirement for it). Pin the tag's commit (`git ls-remote ... 'refs/tags/X^{}'`), not the tag object. Don't add a direct swift-nio-imap dependency unless it uses the same revision SwiftMail pins.
- In test files, `Attachment` is ambiguous (Swift Testing vs SwiftMail); write `SwiftMail.Attachment`.
- `Vendor/GRDB` is a modified copy of GRDB 7.12.1 (SQLCipher enabled, tests removed). Don't add the upstream GRDB package; it would link system SQLite and conflict. Update steps are in `Vendor/GRDB/Package.swift`.
- `Regex` is not `Sendable`; static regexes are marked `nonisolated(unsafe)` and must never be mutated.
- The tracker host list in `TrackerRules` is unverified (written from memory); validate it against real newsletters before relying on it by name.
- HTML test fixtures need valid structure: HTML5 parsing drops a bare `<td>` outside `<table>`, which can make an assertion pass for the wrong reason.
- GreenMail integration suites share one inbox and Swift Testing runs suites in parallel: never assert exact counts of new mail, assert that your own message (unique subject) arrived.
- Real credentials only via environment variables; never write them into files, tests or fixtures.
