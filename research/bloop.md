# Bloop (bloop.email): how it uses AI (read 2026-12-01)

Source: Bloop's own pages, read 2026-12-01 by a research subagent: `/`, `/privacy`, `/pricing`, `/mcp`, `/help`, `/security`. Not read: `/features`, `/mac/changelog` (homepage excerpts only), `/blog`, `/docs`, `/terms`, `/compare`. Nothing here was checked in the app itself; these are Bloop's claims.

## The product
- Native macOS app, macOS 15+, Apple silicon and Intel. Windows, Linux, iPhone and Android "coming soon".
- Gmail, Outlook, iCloud, Yahoo, AOL, Fastmail, Zoho, any IMAP.
- $4.99 once, lifetime, up to 3 devices, 7-day trial. Teams: custom pricing.
- Tagline: "All your inboxes in one place. Native fast. AI enabled." AI and MCP lead the marketing (MCP is the top banner).

## AI: Bloop runs none itself
Every AI feature goes to one of:
- **Apple Intelligence**: "stays on your Mac".
- **Your own API key**: OpenAI, Claude, Gemini, Grok, OpenRouter; mail goes to "the AI provider you picked".
- **Your paid AI plan**, "through its app on your Mac".
- A "local model" is mentioned on the privacy page; Ollama appears only in the comparison table, with no setup described.

"AI on your own key or plan, no fee." Whether AI is on by default is not stated (there is an AI toggle in Settings).

## AI features
| Feature | What the site says |
|---|---|
| Ask your inbox | Plain-language questions across all accounts, with source emails shown; "can archive, move or reply for you too", showing which emails it will change first |
| Write replies | Three suggested answers or a short prompt; rewrite shorter, friendlier, more formal |
| Summarize | "What was said, the dates and amounts, and anything you need to do" |
| Translate | One email or a whole thread, in place |
| MCP ("Works with Claude") | Claude, Claude Code, Codex, Cursor, Antigravity can find, read, label, move, archive, snooze and draft replies; sending needs an opt-in |

Not sold as AI: Send Later, Snooze, Important/Other, Waiting for Reply, subscription cleanup.

## Data and privacy claims
- "We never receive a copy of your email." Mail is stored on the Mac.
- Only the emails you run AI on go to the AI provider, under that provider's terms. Provider retention and training: not stated (except Google user data is never used to train AI, per the Google "Limited Use" section).
- **Mail is not encrypted by the app at rest**: TLS in transit, passwords in Keychain, backups AES-GCM, FileVault recommended.
- No SOC 2, CASA or zero-data-retention claims.
- Website uses PostHog (cookieless by default) and Vercel logs; "no analytics" covers the app only.

## Inconsistencies on their own site
1. The homepage FAQ says AI apps "can't send, delete or move anything"; the MCP section says they can move and archive, and the banner says "send your mail through MCP".
2. The security page calls its connection list "the complete list", then ends with "and others"; Gemini and Grok endpoints are not listed.

## What this means for spider-mail
1. **Bloop is the closest competitor yet**: native Mac, local store, no server in the mail path, BYO AI, macOS 15, $4.99. "Private native Mac mail app" is not a wedge against it.
2. **Our wedge is what can be checked, and Bloop is weakest exactly there**: app-level encryption of the store (Bloop: FileVault), a live ledger enforced by the build (Bloop: a static list that is not complete by its own wording), no website analytics, open source (not stated by Bloop). Their contradictory MCP claims show the risk of agent access without a hard guarantee.
3. **AI is now table stakes in this category**, but Bloop's AI is calls to other companies' APIs: quick to copy and no differentiation. Our AI should be the version only we can prove: on-device first, every cloud call in the ledger with what was sent, agent actions through our outbox with undo. See "AI plan" in `docs/mvp-plan.md`.
4. **Price anchor**: $4.99 once. A paid spider-mail cannot compete on price; free and open source can.

---

# Full-site sweep (read 2026-12-01, second pass)

Read this pass: homepage, /features and all 28 feature pages, /mac/changelog pages 1 to 5 (releases 1.7.15 to 1.7.64, Nov 13 to 29), /blog and its 4 posts, /mcp, /mcp/claude-code, /mcp/claude-desktop, /security, /privacy, /pricing, /terms, /help, /docs (index), /docs/install, /enterprise, /compare (index), /setup, /setup/gmail, /setup/outlook, sitemap.
Not read: changelog pages 6 to 11 (1.7.14 and older), about 30 /compare/* and /alternatives/* pair pages, the SEO sections (/imap-settings, /fix, /glossary, /learn, /tools, /guides), other provider setup pages, Windows pages. Images were read through alt text and captions only, not viewed. Everything is Bloop's own claim; nothing was verified in the app.

## Facts that changed the picture
- Launched 2026-11-04, two people, about 50 point releases in 17 days, "100 users by day 10" (their blog).
- Scope is widening fast: calendar (Google Calendar write), contacts, notes, bookmarks, team chat on threads, assignments, notch, menu bar, widgets, CLI, TUI, MCP.
- Sign in with Google for Gmail shipped 1.7.43 (their Gmail setup guide still documents app passwords only).
- Updates via Sparkle; licence key sent to a payment provider; `brew install --cask bloopemail`.
- Network connections they list include things we would not make: gravatar.com and icons.duckduckgo.com for sender pictures (tells third parties who writes to you), Mozilla servers for a translation model, bloop.email for update and licence checks.
- MCP listens on 127.0.0.1 with a token; "Organise email" is ON by default and includes permanently deleting a folder; no action log or confirmation is described.

## What Bloop has that spider-mail does not

### Worth building (useful every day, fits the wedge, mostly small)
| # | Feature | Bloop | Cost for us |
|---|---|---|---|
| 1 | Send Later | presets + pick a time | Small: the send queue already has a not-before time |
| 2 | Follow-up reminders ("Waiting for Reply" after 2/3/5/7 days) | yes | Small: inverse of our To Reply query |
| 3 | Recipient autocomplete | Apple Contacts sync | Small: from addresses in the local store, no Contacts permission |
| 4 | Move to any folder, Mark All Read, Empty Trash/Junk | yes | Small |
| 5 | Longer, configurable undo (30 s default, 10 s to 5 min), cmd-Z | yes | Small: undo window is a parameter |
| 6 | Default mail app (mailto: links) | yes | Small |
| 7 | Sign-in codes: copy in one click; hide code/sign-in/reset mail and Trash from agents | yes | Small, and the agent rule is a safety gap in our MCP server |
| 8 | Link hover shows the real URL (anti-phishing) | yes | Small; look-alike sender warnings were already on our list |
| 9 | Send from an alias / another address; per-alias signatures | yes | Medium |
| 10 | Calendar invites: show and accept/maybe/decline | yes | Medium (ICS parse + reply), no calendar app needed |
| 11 | Templates | yes | Small |
| 12 | Inline pictures in compose | yes | Medium |
| 13 | Scriptable CLI (`bloop list/search/wait/watch`, man page, completions) + Homebrew cask | yes | Medium: ours is the TUI only; JSON output over the same store |
| 14 | MCP: choose which accounts agents see; snooze and label tools; undo of the agent's last change | yes | Small to medium |
| 15 | Ask your inbox (questions across mail, with sources) | yes | Medium: local search + our AI providers |
| 16 | Sign in with Google | yes | Already planned for beta; needs a Google Cloud project |
| 17 | Custom shortcut presets, density/text size, list-only layout | yes | Medium, polish |
| 18 | Menu bar inbox | yes | Medium |

### Deliberately not building
- Notch, widgets, 16 app icons: decoration, their home turf.
- Team chat, assignments, notes, bookmarks, full calendar: a different product; this is the scope sprawl.
- Sender pictures from Gravatar/DuckDuckGo: leaks your correspondents to third parties. Initials stay.
- Read receipts with tracking: against our "Never" list. (Standard receipt requests without pixels could be considered later.)
- AI rules that act on their own in the background: conflicts with "AI runs only when you click".

## What we have that they do not (per their own pages)
App-encrypted store, live network ledger enforced by the build, open source, no licence or update server, AI off by default with every call logged, an agent activity log, agents unable to send or delete at all, images per sender only for provider-authenticated mail, website without analytics.

## Read on strategy
Do not chase their feature count: two people shipping 3 releases a day will always list more. Close the daily-use gaps in the first table (1 to 8 are each small), keep the provable-privacy claims intact, and let their sprawl be the contrast.
