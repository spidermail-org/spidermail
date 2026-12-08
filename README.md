# Spider Mail

A native email app for the Mac whose privacy claims you can check for yourself.

Most mail apps ask you to trust them. Spider Mail is built so that you do not have to: the code is
open, the app talks to your mail provider and to nothing of ours, your mail is encrypted on your
Mac, and the app keeps a list of every server it connected to, which you can open at any time.

Status: beta. It is used daily by its author; expect rough edges.

## What it does

- Gmail and any IMAP/SMTP account, several accounts in one inbox.
- Conversations shown as chat bubbles, joined by message IDs, never guessed from subjects.
- Inbox tabs (Primary, Updates, Promos), To Reply, Waiting for Reply, snooze, Send Later.
- Undo for everything: sending waits ten seconds, archive, delete and move wait as long as you set.
- Search on this Mac first, then on your server.
- Rich text compose, templates, aliases, signatures, calendar invitations.
- A terminal client and a `spider` command, in the same app.
- First-launch steps that say what the app does with your mail, ask about notifications and add
  the first account. Light, dark or system appearance. Dock count of unread mail from people.
- Optional: AI (summarise, translate, reply suggestions, ask your mail) with the model on your Mac
  or a provider you choose with your own key. Off until you turn it on. Nothing runs in the background.
- Optional: a built-in MCP server so AI agents on your Mac can read and organise mail. Off until
  you turn it on. Agents cannot send or permanently delete.

## Price

The signed, notarized download from the site is free for 7 days and then a one-time purchase, with
no subscription. A licence key is a signed text checked on your Mac
(`Sources/SpiderSync/License.swift`); the app makes no connection to check it. The source is
GPL-3.0: a build you make yourself has no public key in it and so needs no licence.

## The privacy claims, and where to check them

| Claim | Where it is enforced |
|---|---|
| The app connects only where it says | Every connection is written to the network ledger (`Sources/SpiderNet/NetworkLedger.swift`), shown in Window > Network Activity. |
| No code can skip the ledger unnoticed | All connecting code is in one module, `Sources/SpiderNet`, whose HTTP client records each request before sending it. `NetworkBoundaryTests` (`Tests/SpiderSyncTests/PrivacyBoundaryTests.swift`) fails the build if a networking API appears in any other module, if a connecting file does not record, or if an analytics or crash SDK is imported. |
| Mail is encrypted on disk | One SQLCipher database, key in the macOS Keychain (`Sources/SpiderStore/MailStore.swift`). |
| Senders cannot tell when you read mail | Remote content is blocked by `MailHTMLPipeline` (`Sources/SpiderPrivacy`) and again by the web view's rule list (`App/SpiderMail/Views/MessageWebView.swift`). Tracking images are removed even after Load Images. |
| The licence check contacts nobody | A key is verified by its Ed25519 signature in `License.verify`; the trial date and the key are in the Keychain (`App/SpiderMail/Licensing.swift`). SpiderSync cannot open a connection (see the boundary test above). |
| No telemetry, no account, no update pings | There is no such code. "Check for Updates" makes one request, only when you click it (`Sources/SpiderNet/UpdateCheck.swift`). |
| The shipped app has only the entitlements it needs | `dev/release.sh` fails if the signed app has any entitlement beyond sandbox, outgoing network, the sign-in loopback and user-selected files. |

Known limits, stated plainly:

- The list of tracker hosts was written from memory and is not yet validated against real
  newsletters. Tiny and hidden images are caught regardless of host.
- The ledger names the servers the app contacts or that a message names. It cannot see where an
  image server redirects after you chose Load Images.
- "Always load images from this sender" relies on your mail provider's authentication header. A
  provider that adds none weakens that check.
- The `spider` terminal command acts as you and shows all mail. The agent rules apply to the MCP
  server, not to that command.

## Build

Requirements: macOS 15 or later, Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
swift build
swift test                      # offline test suites

# The app
cp App/Signing.example.xcconfig App/Signing.xcconfig    # then set DEVELOPMENT_TEAM
cd App && xcodegen && xcodebuild -project SpiderMail.xcodeproj -scheme SpiderMail \
  -derivedDataPath ../.build/xcode build
```

A stable signing identity matters: with ad-hoc signing macOS asks for Keychain access again on
every rebuild.

Optional, for the integration tests and for trying the app without a real account:

```sh
docker compose -f dev/docker-compose.yml up -d    # local GreenMail: IMAP 3143, SMTP 3025
dev/seed-mail.sh                                  # test messages
SPIDER_GREENMAIL=1 swift test --filter GreenMailTests
```

Sign in with Google or Microsoft needs your own OAuth client; see the comments in
`App/Signing.example.xcconfig` and `App/project.yml`. Without one, accounts sign in with an app
password.

## Layout

| Path | What |
|---|---|
| `Sources/SpiderNet` | The only module that opens connections: IMAP, SMTP, sign-in, unsubscribe, update check, network ledger |
| `Sources/SpiderSync` | Sync engine, outbox, sending queue, compose and message logic; opens no connection |
| `Sources/SpiderStore` | Encrypted store, search, threading, classification |
| `Sources/SpiderPrivacy` | HTML sanitising, tracker removal, link cleaning, sender verification |
| `Sources/SpiderAI` | AI providers and prompts |
| `Sources/SpiderMCP`, `Sources/SpiderTUI` | Agent tools and command line; terminal UI |
| `App/` | The macOS app (SwiftUI and AppKit) |
| `web/` | The site (Next.js): download, pricing and licence keys. Paddle's checkout loads only when Buy is pressed |
| `dev/` | Test server, fixtures, release script |
| `design/icon/` | The icon, generated from a script |

`CLAUDE.md` holds detailed architecture notes, written for the AI assistant used to build this
project and kept current with the code. `docs/mvp-plan.md` is the plan.

## How this was built

Most of the code was written with an AI coding assistant (Claude Code), directed and reviewed by
the author. That is a reason to check the claims above, not to take them on trust, and the table
says where to look.

## Reporting a problem

Privacy or security problems matter most here. Please report them privately first, using the
contact on the site's privacy page, so a fix can ship before details are public.

## Licence

GPL-3.0. See `LICENSE`. The vendored GRDB copy in `Vendor/GRDB` keeps its own licence.
