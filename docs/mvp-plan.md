# spider-mail MVP plan

Decisions (2026-11-30): native macOS in Swift, privacy/local-first is the wedge, personal project.
Competitor references: `research/bytemail-features.md`, `research/competitor-stacks.md`, `research/bloop.md` (closest competitor as of 2026-12-01).

## 1. The hard truth about the wedge

bytemail already sells "no server, no analytics, on-device AI". "Private Mac mail app" alone is not a wedge against them. spider-mail has to be provably more private, not just claim it. Four things bytemail does not do, and structurally can't without changing their business:

1. **Open source.** Anyone can audit the code. bytemail asks for trust.
2. **Zero vendor connections.** bytemail phones home for licence checks (hashed Mac ID + Mac name), update checks and read-receipt pixels. spider-mail talks only to your mail provider. Nothing else.
3. **Encrypted local store.** bytemail's cache is plain SQLite relying on FileVault. spider-mail encrypts the message database itself (SQLCipher, key in Keychain).
4. **Live network ledger.** bytemail publishes a static list of connections. spider-mail shows every outbound connection it actually made, in the app, in real time. Verifiable, not promised.

**Update 2026-12-01 (Bloop):** Bloop (bloop.email, $4.99 once) is closer than bytemail: native Mac, no server in the mail path, mail on the Mac, AI only through Apple Intelligence or the user's own key/plan, MCP for agents. It does not encrypt the store itself (FileVault), its "complete" connection list ends in "and others", and its site contradicts itself on what agents can do. So points 1, 3 and 4 above still hold against it; point 2 alone does not set us apart. AI is now expected in this category; see the AI plan below.

Plus stances, written into the README: no read receipts (we never track recipients), no cloud AI by default, no telemetry, no account with us.

Target user: privacy-minded professionals and developers on Mac (journalists, lawyers, security people, devs) who today use Apple Mail, Thunderbird or Mimestream and distrust closed apps.

## 2. MVP scope

The MVP is done when **you can use it as your only mail app for 2 weeks** on 2+ real accounts.

### In
| Area | Feature | Notes |
|---|---|---|
| Accounts | Generic IMAP/SMTP, iCloud, Yahoo, Fastmail, Gmail via app password | iCloud and Yahoo only offer app passwords to third-party clients. For Gmail it avoids Google's restricted-scope OAuth review (see risks). Same split bytemail uses. |
| Accounts | Outlook.com / Microsoft 365 via Microsoft OAuth (required) | Microsoft no longer accepts passwords over IMAP, so without OAuth there is no Outlook support. Native-app OAuth with PKCE in the system browser, token in Keychain, no server of ours. |
| Sync | IMAP IDLE push, catch-up on wake/network change, offline cache | |
| Inbox | Unified inbox, per-account inboxes, folders, threading, unread counts | |
| Actions | Archive, delete, move, flag, read/unread, multi-select, undo for these | |
| Reading | Plain + HTML mail in a locked-down WKWebView (no JS), attachments, Quick Look | |
| Writing | Compose, reply, reply all, forward, attachments, drafts synced to server, per-account signature | Plain text + basic rich text. No Markdown yet. |
| Writing | Undo Send (delay queue) | Cheap, high value. |
| Search | Local full-text search (SQLite FTS5) across accounts, `from:` `has:attachment` `is:unread` | Server-side fallback search is post-MVP. |
| Keyboard | One shortcut set (Gmail style) + ⌘K search | |
| Notifications | Native notifications, Dock badge | |
| **Privacy (wedge)** | Remote images off by default, per message / per sender allow | |
| **Privacy (wedge)** | Tracking pixel removal + link tag cleaning (utm_*, fbclid, gclid, mc_eid, _hsenc) | |
| **Privacy (wedge)** | One-click unsubscribe (RFC 8058 + mailto) | |
| **Privacy (wedge)** | SQLCipher-encrypted store, credentials in Keychain | |
| **Privacy (wedge)** | Network ledger view | Log every socket the app opens: host, port, purpose, time. OAuth sign-in and token-refresh hosts (Microsoft, later Google) are logged like everything else. |
| **Privacy (wedge)** | Zero vendor connections; updates via Sparkle with a manual "check for updates" default, or Homebrew only | Decide in M0. |

### Beta (during M5)
- **Sign in with Google** for Gmail, from our own Google Cloud project kept in testing mode. Lets beta users skip the app-password setup. Testing mode allows a limited number of test users (believed to be 100; check Google's current limits) behind an "unverified app" warning, with no review. App passwords stay as the fallback.

### Out (post-MVP, in rough priority)
0. Google OAuth verification (restricted-scope review + yearly security assessment) to lift the test-user cap. Only with real traction.
1. AI, the provable way (replaces "local AI only"; reason: research/bloop.md). In order:
   a. On-device first: summaries, reply suggestions, translation with Apple's Foundation Models (macOS 26 only; hidden on 15). Nothing leaves the Mac.
   b. Your own key, explicit opt-in per provider, off by default. Every call recorded in the network ledger with host, which messages and how many characters were sent. Nobody else can show that without building the ledger.
   c. Local models (Ollama / LM Studio on localhost) as the private alternative to (b).
   No AI server of ours, ever.
   Second batch 2026-12-01: scriptable `spider` commands, per-account agent visibility, templates, aliases, calendar invitations (accept/maybe/decline).
   Daily-use batch 2026-12-01: Send Later, Waiting for Reply, recipient suggestions, move to folder, Mark All Read, Empty Trash, adjustable undo, default mail app, sign-in code copy and hiding from agents, link destination tooltips and warnings.
   MCP server built 2026-12-01 (`Spider Mail --mcp`): read, search, archive, trash, flag, mark read, drafts; no send, no permanent delete; off by default; every call in Agent Activity.
   Terminal client built 2026-12-01: `spider` (sidebar, list, reader, tabs, search, archive/trash/flag/read, undo, compose and Undo Send), same engine as the app, one engine at a time.
   Built 2026-12-01: summarize, translate, reply suggestions, rewrite; providers Apple on-device, local model server, Anthropic, OpenAI, OpenRouter. On-device tested for real; cloud providers tested against recorded request/response shapes only (no key used).
2. OpenPGP / S/MIME. Strong fit for the wedge, but Swift PGP libraries are weak (ObjectivePGP is not free for commercial use; GopenPGP needs a Go bridge). Needs its own spike.
3. Rules (local, per account), snooze, send later, remind if no reply.
4. Screener for new senders, phishing / look-alike domain warnings.
5. Local MCP server (bytemail and Bloop both lead with it). Every agent action goes through the outbox, so it shows in the app, can be undone within the window and lands in the ledger; sending off unless enabled per session. Moves up to just after (1a) once the MVP ships.
6. Templates, aliases, multiple signatures, Gmail labels as first-class.
7. Notch and widgets. Nice, but it's bytemail's home turf; don't compete there early.

### Never
Read receipts, telemetry, account system, any server in the mail path.

## 3. Architecture

```
SwiftUI + AppKit app (macOS 15+, Apple silicon; swift-nio-imap 0.5.0 requires macOS 15, see docs/m0-findings.md)
 ├─ UI layer           SwiftUI views, AppKit where needed (list perf, WKWebView host)
 ├─ App state          @Observable stores per account / mailbox / thread
 ├─ Sync engine        actor per account: IMAP connection pool, IDLE, UID/MODSEQ sync (CONDSTORE/QRESYNC when available)
 ├─ Mail protocol      IMAP + SMTP via SwiftMail (BSD-2), behind our own facade (decided in M0)
 ├─ MIME              SwiftMail's EML parser/serializer, checked against Tests/Fixtures/mime
 ├─ Privacy pipeline   HTML sanitiser -> tracker removal -> link cleaner -> WKContentRuleList (blocks remote loads)
 ├─ Store              GRDB + SQLCipher, FTS5 index, attachment blobs on disk (encrypted)
 ├─ Secrets            Keychain (passwords, OAuth tokens, DB key)
 └─ Network ledger     every outbound socket goes through one wrapper that records it
```

Key choices:
- **Sync model:** local DB is the read model; the UI only reads the DB. Server actions are queued in an outbox table, applied optimistically, retried, rolled back on failure. This one decision gives you offline, undo and speed.
- **Privacy pipeline sits between the store and the renderer**, so nothing raw ever reaches WKWebView.
- **All networking through one module** so the ledger can't be bypassed. Enforce with a lint/test that greps for `URLSession`/`NWConnection` outside it.

## 4. Milestones

Estimates assume one developer, part-time. They are rough guesses, not commitments.

| # | Milestone | Done when | Est. |
|---|---|---|---|
| M0 | Spikes | IMAP library chosen (swift-nio-imap vs MailCore2 vs own), MIME parser chosen, SQLCipher + GRDB + FTS5 working, Gmail app-password IMAP login works | 2 wks |
| M1 | Read-only client | Add IMAP account, sync folders + last 30 days, threaded list, read HTML safely, IDLE push, notifications | 4 wks |
| M2 | Actions + compose | Archive/move/flag/delete with outbox + undo, compose/reply/forward, SMTP send, drafts sync, undo send | 4 wks |
| M3 | Privacy wedge | Image blocking, tracker + link cleaning, unsubscribe, encrypted store, network ledger | 3 wks |
| M4 | Multi-account + search | Unified inbox, iCloud/Yahoo/Fastmail/Gmail tested with app passwords, Microsoft OAuth (sign-in, token refresh, XOAUTH2 for IMAP and SMTP) working for Outlook.com and a Microsoft 365 account, FTS search, keyboard set | 4 wks |
| M5 | Dogfood + beta | 2 weeks as sole mail client, crash-free, signed + notarised .dmg, open-source repo public, Google sign-in in testing mode | 3 wks |

Total: about 20 weeks part-time (2 + 4 + 4 + 3 + 4 + 3). M4 and M5 each gained a week for OAuth work.

## Progress (2026-11-30)
- M0 done (findings in docs/m0-findings.md), except the real-provider test, which needs the owner's app password.
- M1 done: sync engine (folders, incremental sync, flags, deletions, UIDVALIDITY), IDLE push, bodies through the privacy pipeline, SwiftUI app.
- M2 done: outbox with undo (read, flag, archive, trash, permanent delete), compose/reply/forward/attachments, Undo Send, drafts mirrored to the server, multi-select. Ahead of the M2 plan: Undo Send and the privacy pipeline (M3) were built early.
- M4 mostly done: search, keyboard, Microsoft sign-in (client ID pending), multiple accounts, threading and tabs, snooze, CONDSTORE fast path. Not done: iCloud/Yahoo/Fastmail tested (only Gmail and GreenMail so far), Outlook/Microsoft 365 tested (needs the client ID).
- MVP gaps found 2026-12-01 and closed: received attachments (Quick Look, open, save), notifications + Dock badge, catch-up after sleep/network change. Per-account signatures and search filters (from:, is:unread/read, is:flagged, has:attachment) done the same day. Per-sender images (only for provider-authenticated mail) and editing drafts from other devices done the same day. Basic rich-text compose done the same day, which completes the MVP "In" list (provider testing aside).
- M5 started 2026-12-01: release pipeline (`dev/release.sh`: Developer ID, audit, signed .dmg; notarization once a notarytool profile exists). Bundle ID is com.nihaln.spidermail.
- M3 mostly done: network ledger (recorded at every connection point, build-time boundary test, lsof verification script), one-click unsubscribe, encrypted store, tracker/image/link protection. Remaining: update channel.

## 5. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| IMAP/MIME correctness (the real work in a mail client) | High | Spend M0 on it. Test against Gmail, iCloud, Fastmail, Dovecot in Docker. Corpus of ugly real-world MIME as fixtures. |
| Gmail OAuth restricted scopes need Google verification + yearly security assessment | High cost | App passwords for MVP (needs 2-Step Verification on the account; Workspace admins can block them). Google sign-in in testing mode for the beta. Pay for verification only with traction. |
| App-password setup puts people off at first launch | Medium | In-app step-by-step guide per provider with a direct link to the provider's app-password page. |
| Microsoft OAuth app registration and consent (some Microsoft 365 tenants block unknown apps) | Medium | Register a public client early in M4; document the admin-consent link for work tenants. |
| swift-nio-imap is low-level, no SMTP, no high-level client | Medium | Budget for a thin client layer; MailCore2 as fallback despite age. |
| "Private" is crowded (bytemail, Canary, Mimestream) | High | Lead with open source + network ledger + encrypted store, things others can't copy quickly. |
| Open source + paid app conflict | Medium | Decide later: donations, paid notarised builds with free source, or App Store convenience pricing. Not an MVP blocker. |
| HTML rendering security (WKWebView) | High | JS off, content rule list blocks all remote loads, sanitise before render, no file:// access. |

## 6. Open decisions (yours)
1. Licence: GPL-3.0 (keeps forks open) vs MIT/Apache (wider adoption). Recommendation: GPL-3.0, it fits the wedge.
2. Update channel: Sparkle with no auto-check, or Homebrew-only. Recommendation: Sparkle, auto-check off by default, logged in the ledger.

Decided 2026-11-30: Microsoft OAuth is in the MVP (required for Outlook); Google sign-in comes in the beta, in testing mode.
