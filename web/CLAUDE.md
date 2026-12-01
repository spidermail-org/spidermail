# Spider Mail website

The download page for Spider Mail. Next.js 16 (App Router, Turbopack), React 19, Tailwind v4, set up the
way `~/Documents/Mine/macroom/web` is (same versions, standalone Docker image behind the shared nginx).
This Next version differs from older ones: read `node_modules/next/dist/docs/` before using an API.

```sh
npm run dev      # http://localhost:3000 (scripts set NEXT_TELEMETRY_DISABLED=1)
npm run build
npm start
npx eslint app components lib
```

## Rules that are the product, not style

- **No third-party requests.** No analytics (macroom uses Webyz; this site deliberately does not), no
  webfonts (system stack only), no CDN, no embeds. The footer says "loads nothing from any other server";
  keep it true or change it. Check with the browser's network panel after any change.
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

## Layout

```
app/page.tsx          hero, privacy (ledger), features, details + download card
app/download/         per request: 307 to /releases/<newest dmg>, or "not published yet"
app/privacy/          the privacy policy; "Claims must be code" applies to every sentence, and UPDATED is the
                      date of the last text change
app/api/health        container healthcheck
lib/releases.ts       reads and validates public/releases.json (file name, sha256, date shapes)
lib/site.ts           NEXT_PUBLIC_SITE_URL (required in Docker), NEXT_PUBLIC_SOURCE_URL (repo link,
                      shown only when set: no "open source" claim without a link to check),
                      NEXT_PUBLIC_CONTACT_EMAIL (contact line on /privacy, shown only when set)
```

## Releasing

1. `NOTARY_PROFILE=<profile> dev/release.sh` (repo root): builds, audits, notarizes, then copies the DMG
   to `releases/` and adds it to `public/releases.json`.
2. Copy the DMG to the server's releases folder (served by nginx at `/releases/`, not by Next; file
   names are never reused, so it can be cached as immutable).
3. Commit `public/releases.json` and redeploy: `docker compose --env-file .env.local up -d --build`.

Copy the DMG before deploying: the page links to it as soon as it is live.
