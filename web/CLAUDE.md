# Spider Mail website

The download page for Spider Mail. Next.js 16 (App Router, Turbopack), React 19, Tailwind v4, set up the
way the author's other site (macroom) is: same versions, standalone Docker image behind a shared nginx.
This Next version differs from older ones: read `node_modules/next/dist/docs/` before using an API.

```sh
npm run dev      # http://localhost:3000 (scripts set NEXT_TELEMETRY_DISABLED=1)
npm run build
npm start
npx eslint app components lib
```

## Rules that are the product, not style

- **Paddle only on request.** `/pricing` loads Paddle's script when the visitor presses Buy and not
  before. The footer and `/privacy` say so; keep it that way.
- **One third-party request: Webyz analytics** (the script tag in `app/layout.tsx`, added 2026-12-02 at
  the owner's request; cookieless, honours Do Not Track). It is on the website only: the app has no
  analytics. Nothing else from another server: no webfonts (system stack only), no CDN, no embeds. The
  footer and the "This website" section of `/privacy` describe exactly what is loaded and sent; change
  them with the tag. Check with the browser's network panel after any change.
- **Claims must be code.** Every privacy and feature sentence maps to something the app does
  (`components/Privacy.tsx` names the sources). Changing the app's behaviour means changing the page.
  The ledger drawing uses the app's real detail strings.
- **The drawings are made up.** `AppMock` and the ledger are drawn, never screenshots, so no real mail
  or address can appear. Colours come from `App/SpiderMail/Views/Theme.swift`.
- **Only notarized builds are listed.** `public/releases.json` is written by `dev/release.sh` after Apple
  accepts notarization; never edit it by hand. The app's "Check for Updates" reads the same file at
  `/releases.json`, so its shape is an interface: change `lib/releases.ts` and `UpdateChecker` together. Empty list = the page and `/download` say "Not published
  yet" instead of a dead link. The card says "notarized by Apple" for every entry, so an unnotarized
  entry would make it lie.

## Payments (Paddle, one-time purchase in tiers)

The app is free for 7 days, then needs a licence key (`License` in the app's SpiderSync). The site
sells the key. Facts about Paddle's API were read from developer.paddle.com on 2026-12-08; re-check
before changing `lib/paddle.ts` or `components/BuyButton.tsx`.

- **Tiers** (`lib/pricing.ts`): `PRICING_TIERS` JSON in the server's `.env.local`, cheapest first, last
  one without a seat limit. Each tier is its own Paddle price. No price is written in code. `usd` is
  what the page prints and the Paddle price is what is charged: change both together. When a tier
  sells out, archive its price in Paddle (the client token is public, so an active cheap price could
  still be bought directly).
- **Count** (`lib/sales.ts`): transaction IDs of completed licence sales in `/data/sales.json` on the
  `data` volume. Added by the webhook and by `/api/license`, by ID, so never twice. Refunds are not
  subtracted. Paddle's list API has no price filter and the account sells another app, which is why
  the count is kept here.
- **Checkout** (`components/BuyButton.tsx`): Paddle.js is fetched from cdn.paddle.com only when Buy
  is pressed, then an overlay checkout opens for the current tier's price. On `checkout.completed`
  the buyer is sent to `/license?txn=...`.
- **Key** (`/api/license`, `lib/license.ts`): asks Paddle whether the transaction is a paid purchase
  of one of our prices, then signs `{v, txn, at}` with Ed25519. Nothing is stored; the receipt's
  transaction ID gets the key again. No email is sent by us.
- **Webhook** (`/api/paddle/webhook`): `transaction.completed` only; verifies `Paddle-Signature`
  (HMAC-SHA256 of `ts:rawBody`, 5 minute window), then confirms with Paddle's API before counting.
- **Server-only settings** in `.env.local` (runtime, through `env_file`): `PADDLE_ENV` (sandbox or
  live), `PADDLE_CLIENT_TOKEN`, `PADDLE_API_KEY` (needs transaction.read), `PADDLE_WEBHOOK_SECRET`,
  `PRICING_TIERS`, `LICENSE_PRIVATE_KEY`. Never commit, print or paste them. The key pair comes from
  `node scripts/make-license-keypair.mjs >> .env.local` (it refuses to print the private half on
  screen); the public half goes into the app's `App/Signing.xcconfig`. Losing the private key means
  no new keys; replacing it invalidates every key sold.
- **Sandbox is tested on this Mac only; the server gets live values only.** Local `web/.env.local`:
  `PADDLE_ENV=sandbox`, the sandbox `PRICING_TIERS` (in `deploy/payments.env.example`), sandbox
  client token and API key, `SALES_FILE=.data/sales.json` (gitignored) and its own test
  `LICENSE_PRIVATE_KEY`. No webhook secret is needed locally: `/api/license` counts the sale too.
  The debug app accepts those test keys with `SPIDER_DEV_LICENSE_PUBLIC_KEY=<public half>`. Never
  point a sandbox webhook at spidermail.app.
- **Buy needs a download.** With live payments, `/pricing` shows Buy only when `latestRelease()`
  returns a release (downloads open and a notarized build listed); test mode is exempt. So live
  values can sit on the server before the app is published.
- **Terms and refunds** (`/terms`, `/refund`, shared pieces in `components/Legal.tsx`): full refund
  within `REFUND_DAYS` (14, `lib/site.ts`) for any reason, decided 2026-12-08. `/terms` promises
  that a key has no end date and keeps working with every version released before any separately
  sold major version: keep `License` true to that. `NEXT_PUBLIC_LEGAL_NAME` (build argument) puts
  the seller's legal name on `/terms`; `NEXT_PUBLIC_CONTACT_EMAIL` is where refund requests go.
- Unset or malformed settings fail closed: `/pricing` says prices are not set, or that buying is not
  open, and `/api/license` answers "unavailable".
- Verified 2026-12-08 in the sandbox, on this Mac: checkout opens on localhost, a test payment
  completes, `/license` shows the key, the transaction ID returns it again, the count drops, and the
  debug app accepts the key (Settings > Licence). A sandbox key fails against the production
  public key.
- Live since 2026-12-08: the server has `PADDLE_ENV=live`, the live tiers, client token, API key
  (transactions read, no expiry) and webhook secret; live Paddle has product "Spider Mail" with three
  one-time prices and a webhook destination for `transaction.completed`. Buy stays hidden until a
  release is offered. Secrets were moved from Paddle's Copy button through the clipboard by a
  command that checks the prefix and never prints the value; do it that way again.
- Not verified yet: the webhook path with a real event, the cookies Paddle's checkout sets, and
  whether Paddle's receipt prints the transaction ID in the `txn_` form.

## Layout

```
app/page.tsx          hero (window drawing, four facts), privacy (ledger + claim cards), features, extras
                      (terminal, AI, agents), FAQ, details + download card
app/download/         per request: 307 to /releases/<newest dmg>, or "not published yet"
app/pricing/          the tiers with real counts, the Buy button, payment FAQ (per request)
app/license/          shows the key for ?txn=..., and a field to type a transaction ID
app/api/license       the key for a paid transaction; app/api/paddle/webhook counts sales
app/privacy/          the privacy policy; "Claims must be code" applies to every sentence, and UPDATED is the
                      date of the last text change
app/api/health        container healthcheck
lib/releases.ts       reads and validates public/releases.json (file name, sha256, date shapes)
lib/site.ts           NEXT_PUBLIC_SITE_URL (required in Docker), NEXT_PUBLIC_SOURCE_URL (repo link,
                      shown only when set: no "open source" claim without a link to check),
                      NEXT_PUBLIC_CONTACT_EMAIL (contact line on /privacy, shown only when set)
```

## Look

Dark page with a violet glow, light when the system is light (`data-theme="light"` on `<html>` forces
light, for checking both on one Mac). Patterns borrowed from scenesmac.com and snapkiwi.com: floating
pill nav, two-tone headlines (`SectionHeader`), card grids with a small drawing per card. Classes in
`app/globals.css`: `stage` (glow), `tile` (card), `inset` (drawing panel), `btn`, `kbd`. Two colour
sets: the site's (canvas, surface, line) and the app's (card, selection, bubbles) used inside drawings;
`.app-light` pins a drawing to the light app. `WebBackdrop` draws the icon's web behind the hero.
The hero window plays a 14 s loop in CSS only (`demo-*` keyframes at the end of `globals.css`, timeline
in the comment there): a reply arrives, an answer is typed and sent, the Undo bar runs down. It is a
drawing that moves, not a recording, so the no-real-mail rule holds; it stops under reduced motion.
To check a moment, pause `document.getAnimations()` and set `currentTime`.
Every drawing shows only real things: the list keys are `MessageListView.handleKey`, snooze labels are
`SnoozePreset`, the terminal rows use `MailCLI`'s column layout, the four permissions are the
entitlements `dev/release.sh` allows. A single-column grid needs `grid-cols-1`, or a long row widens
the page on phones. `/download` links are plain `<a>`, never `next/link` (prefetch would follow the
redirect to the disk image).

## Deploying (same server and shared proxy as macroom)

Live at https://spidermail.app, behind Cloudflare. On the server the repo is `~/apps/spidermail`
(a clone of origin); nginx is the shared `nginx-proxy` in `~/apps/nginx`. Change code here, commit,
push, then on the server:

```sh
cd ~/apps/spidermail && git pull && cd web && docker compose --env-file .env.local up -d --build
```

Never edit files on the server (conflicts on the next pull). The only server-only files are
`web/.env.local` (gitignored: NEXT_PUBLIC_SITE_URL, optional NEXT_PUBLIC_CONTACT_EMAIL,
NEXT_PUBLIC_SOURCE_URL, NEXT_PUBLIC_DOWNLOADS_OPEN) and the nginx copy of `deploy/spidermail.app.conf`.

**Downloads are closed** until `NEXT_PUBLIC_DOWNLOADS_OPEN=1` (`lib/site.ts`): buttons say "Coming
soon", `/download` says "Not published yet", no release is shown. `public/releases.json` is still
served as a file (the app's update check reads it), but its disk image is not on the server. To
open: mount a releases folder into nginx-proxy and enable the `/releases/` block in the conf (see
its last comment), copy the disk image there, set the variable, rebuild.

Because Cloudflare is in front, the "This website" section of `/privacy` names it. Keep Cloudflare
features that inject scripts or cookies (Web Analytics, Rocket Loader, email obfuscation, bot
challenges) off, or the footer's "sets no cookies" and the privacy page's list of what loads stop being true.

## Releasing

1. `NOTARY_PROFILE=<profile> dev/release.sh` (repo root): builds, audits, notarizes, then copies the DMG
   to `releases/` and adds it to `public/releases.json`.
2. Copy the DMG to the server's releases folder (served by nginx at `/releases/`, not by Next; file
   names are never reused, so it can be cached as immutable).
3. Commit `public/releases.json` and redeploy: `docker compose --env-file .env.local up -d --build`.

Copy the DMG before deploying: the page links to it as soon as it is live.

<!-- BEGIN:nextjs-agent-rules -->

# This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->
