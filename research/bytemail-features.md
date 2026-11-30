# bytemail (bytemailapp.com) - feature teardown

Source: bytemailapp.com, read 2026-11-30 (homepage + hero video, /features + 10 feature pages, /mcp, /pricing, /privacy, /download, /integrations, /alternatives, /faq, /changelog with all 36 releases expanded, /roadmap).
There is no /docs page (404). The MCP page and the FAQ are the closest thing to docs. /roadmap renders empty.

## Product snapshot
- Native macOS email client, Swift (SwiftUI + AppKit), no bundled browser engine. Apple silicon only, macOS 14+. Current Mac version 1.9.75, .dmg about 20 MB, Developer ID signed and notarised, also on Homebrew (`brew install --cask bytemail`).
- iPhone app 1.0 shipped 26 Nov 2026 (iOS 26+), covered by the same licence.
- No backend in the mail path: Mac talks IMAP/SMTP/JMAP straight to the provider. No account to create with bytemail.
- Windows and Linux "not planned".
- 11 UI languages: English, Armenian, Chinese (Simplified), Dutch, French, German, Italian, Polish, Russian, Spanish, Ukrainian.
- Solo maker ("By Serg"), support via Discord + hello@ email, affiliate program at 30%.
- Changelog stats: 36 releases since September 2026, 376 entries (193 new, 98 improved, 85 fixed, 40 "you asked for it").

## Pricing
- Monthly $3.99, Yearly $39.90 (2 months free), Lifetime $99 (Black Friday $69 until 7 Dec 2026).
- 7-day free trial, everything unlocked. One plan, no tiers, no per-account fees.
- One licence = up to 5 devices (Mac + iPhone). iPhone unlocks via iCloud Keychain.
- Licence key delivered by email, "lost key" recovery on /download.

## Accounts and protocols
- Gmail / Google Workspace (app password), iCloud (app password), Yahoo (app password), Outlook.com and Microsoft 365 (Microsoft OAuth in browser, "without IMAP" i.e. Graph-style), Fastmail (JMAP with API token), any IMAP server (custom domains, own server, separate SMTP login, option to skip encryption for local servers).
- Unlimited accounts, mixed providers, unified inbox.
- Push via IMAP IDLE, catch-up sync after sleep/network change.
- Credentials in macOS Keychain; local SQLite cache in app container.
- "Download all mail" option, "On My Mac" local mailboxes with import (100k+ messages).
- Move mail between accounts.

## Inbox and organisation
- Unified "All inboxes" plus per-account inboxes, each account has its own picture, colour and unread count.
- Smart tabs: All, Primary, Updates, Promos (classified on device), Notification senders tab, custom tabs.
- To Reply smart mailbox (conversations waiting on you; skips pitches/promos), "Never needs a reply".
- Flagged, Subscriptions, Snoozed, Scheduled pages.
- Screener for first-time senders (allow/block).
- Sidebar: filters over folders, pinned folders, reorderable, collapsible with unread counts, nested folders, folder icons, create/rename/delete folders.
- Gmail labels as sidebar items and chips, multiple labels per email.
- Pin conversations, Mark All as Read, unread-only toggle, two-line preview, newest-first option, list by date.
- Grouping: "Ten Jira emails, one row".
- Customisable home screen ("Put things away").
- Overnight autopilot with an Overnight review row in the sidebar (⇧⌘O).

## Reading
- Chat-style threads (bubbles, newest at bottom) or Classic view, per account; "Auto chat or classic".
- Designed/HTML mail rendered safely on a white card, dark-mode support for designed mail.
- Emoji reactions (Gmail-compatible).
- Translation in place (macOS 15+), Show Original.
- People cards, sender details, "how you know someone" on hover, real sender pictures (Contacts, brand favicons, initials).
- Link hover shows real URL; Show All Headers; save message as PDF; print.
- Calendar invitations as cards with Accept / Maybe / Decline and Add to Calendar.
- Find in conversation (⌘F / ⌘G), see how much of a thread is new, see which message a reply answers.
- Quick Look attachments, save all attachments.
- Phishing and spoofing warnings: look-alike domains, brand impersonation, link mismatch confirmation.
- Sign-in codes with Copy button in notification; magic links get Open Link; used codes auto-archive.

## Writing
- Rich-text composer, Markdown writing, right-to-left support, spell check, inline images with size control, attachments by drag-and-drop, preview attachments while writing.
- Drafts saved as you type and mirrored to the server Drafts folder.
- Per-account signatures, several per account, HTML signatures, visual signature designer (no HTML), import Gmail signature, signatures per alias.
- Send-as aliases with own signature and Reply-To; replies from the address mail was sent to (catch-all supported).
- Always-Bcc per account, Send & Archive, Send Again, edit forwarded content, @mentions, reply to any message in a thread, add people to reply.
- Templates: ⌃T picker, placeholders {first_name} {name} {my_name}, keeps formatting, iCloud sync, 5 starter templates.
- Compose from anywhere (global), separate windows for conversations and new messages.
- Undo Send (5-30 s or off, ⌘Z), undo for archive/trash/move.

## Snooze, scheduling, reminders
- Snooze to provider-side Snoozed folder, returns unread on top (Fastmail uses server-side snooze).
- Send later from a local outbox; optional background helper sends with app closed.
- Remind me if no reply (1 day / 3 days / week / date), auto-cleared when they answer.
- Natural-language time field: "2h", "tonight", "fri 3pm", "dec 24 10:00".
- Nudge in one click.

## Rules and filters
- One rule set across all accounts or per account, ordered, Stop action.
- Conditions: From, To, Cc, Subject, body text, attachment, flagged, mailing list, day/time/date received, and AI natural-language conditions ("is a receipt").
- Actions: move (cross-account), archive, mark read, flag, add Gmail label, snooze, pin, trash, spam.
- Create Rule from This Sender, Apply to Inbox now, Run All Rules. Results written to server.

## Search
- Local index, results as you type across all accounts (⌘K or /), offline.
- Server fallback for older mail, marked as "found on the server".
- Operators: from:, has:attachment, is:unread, before:, after:, plus filter chips; people-first results.

## Privacy and anti-tracking
- Tracking pixels removed before render (23 named services: Mailchimp, HubSpot, SendGrid, Superhuman, etc., plus any personalised invisible image).
- Link tag cleaning (utm_*, mc_eid, _hsenc, fbclid, gclid), click-tracker links named.
- Remote images off by default, per-message (⇧⌘I) or per-sender (⌥⌘I) loading; never in Spam.
- One-click unsubscribe (RFC 8058), mailto and web fallbacks, optional archive of past mail; Subscriptions list ranked by volume.
- Block sender or whole domain to Trash; blocked list in Settings.
- No analytics or telemetry. Full list of outbound connections published on /privacy.

## Read receipts (opt-in)
- Tracking image with Apple Mail Privacy Protection opens filtered out.
- First-open time and count, notification (also in notch and on iPhone), per-message choice, standard MDN receipt option.
- Only server component: bytemailapp.com/api/opens (hash of random code, time, auto-load flag; push token; deleted after 60 days).

## AI assistant
- Providers: Apple Intelligence on device (macOS 26), ChatGPT plan sign-in, Claude / OpenAI / OpenRouter API keys, LM Studio or Ollama local (also on LAN). Keys in Keychain, no bytemail server.
- Thread summaries, suggested replies, full drafts in your tone, Rewrite (shorten, soften, tidy), translation, write an email from one line.
- "Talk to your inbox": ask "What's waiting on me today?" with linked conversations.
- Promises tracking (commitments you made), knows contacts and calendar, custom AI shortcuts, connectors.
- Overnight autopilot that triages and prepares review cards.

## MCP server (built in)
- Runs locally from the app binary (`ByteMail --mcp`), off by default, per-account opt-in.
- Clients: Claude desktop (one-click extension), Claude Code, Codex, Gemini CLI, Cursor, LM Studio, VS Code, Windsurf.
- 27 tools, e.g. search_messages, get_thread, find_attachments, find_contacts, list_threads, create_draft, update_draft, archive, snooze, remind_if_no_reply, create_folder, send_draft, create_rule, remove_label, unsubscribe.
- Safety: sending, rules, label removal, unsubscribe/block need confirmation inside bytemail; >25 conversations asks first; no delete; Spam/Trash hidden; one-time codes and reset links redacted; email marked as untrusted data; Activity log with Undo; drafts tagged "Drafted by <app>".

## Notch, notifications, widgets
- New mail expands out of the MacBook notch (sender, subject, first lines); hover to keep, click to open.
- From the notch: reply, ready replies, open links, mark read, archive, delete.
- Notch animations: sign-in code with Copy, paper-plane send with Undo countdown, "eyes" on read receipt, alarm clock for returning snooze.
- Drop files on the notch to start an email.
- Settings › Notch per account/sender/type.
- Desktop / Notification Center widgets: Unread, Inbox (M/L), Accounts (S/M).
- Native notifications with actions, Dock badge, menu bar item, custom sounds.

## Keyboard
- Presets: Gmail, Outlook, Apple Mail (⌘-only), Superhuman; fully customisable, synced via iCloud; ? cheat sheet; ⌘J action menu; number keys switch tabs; keyboard account switching.

## Look and feel
- Light / Dark / System, accent colours, colour themes, window background Solid / Glass / Clear, resizable panes, scalable UI ("make bytemail as big as you like").

## Sync and multi-device
- iCloud sync of account setup (optionally passwords), aliases, signatures, templates, rules, preferences, shortcuts. Never mail.
- New Mac picks up accounts from iCloud; iPhone imports Mac accounts.
- iPhone push works while bytemail runs on one of your Macs (Mac relays; alert carries no content).

## Hero video (35 s, hero.mp4) - what it shows
1. Three-pane unified inbox (All inboxes, Flagged, To Reply, Subscriptions, per-account sidebar), Primary/Updates/Promos tabs, "Needs reply" and "Copied" code chips, AI Summary card above a thread, inline reply bar with account picker.
2. AI panel answering "What's waiting on me today?" with steps ("Reading your unread mail 7 conversations", "Checking what needs a reply 2 people") and linked threads; footer "ChatGPT reads and tidies your mail with ByteMail's tools. Nothing is sent."
3. ⌘K search palette across all accounts with has:attachment chip, "3 results · every account, on this Mac".
4. Settings › General: Theme, accent colour, Glass window background, account pictures, switching the whole UI to a red accent dark theme.
Other images on the site are reviewer avatars only; product UI elsewhere is built as HTML mockups (notch, widgets, tracker card, rule builder, template picker, unsubscribe list, block-sender sheet).

## Positioning and competitors (their own comparison, Nov 2026)
- Compared against Airmail, Spark, Superhuman, Canary Mail, Mimestream, Thunderbird, Apple Mail, Outlook for Mac, Mailbird.
- Claimed differentiators: notch mail, desktop widgets, built-in MCP server, bring-your-own AI model, code copy from banner, phishing warnings, no server in the mail path, $3.99 price.
- Social proof: #1 Product of the Day on Uneed, #2 on Product Hunt; r/macapps threads.
- SEO landing pages: native Mac email, Apple silicon email, multi-account, privacy-focused, unified inbox, webmail alternatives, no cloud sync, beautiful Mac email, for power users, for privacy professionals. Blog: 9 posts (e.g. what-is-imap, gmail-alternatives-mac, recover-deleted-email).
