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
