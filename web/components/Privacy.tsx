import { SOURCE_URL } from "@/lib/site";

import { BoxIcon, EyeOffIcon, LedgerIcon, LinkIcon, LockIcon, NoSignalIcon } from "./icons";

/*
 * Every claim here is something the code does, not an intention. If the app changes, this
 * changes with it: the ledger kinds are NetworkLedger.Kind, the store is SQLCipher in SpiderStore,
 * the image and tracker handling is MailHTMLPipeline, the entitlements are what dev/release.sh
 * audits.
 */
const CLAIMS = [
  {
    icon: LedgerIcon,
    title: "Every connection, written down",
    body: "Signing in, syncing, push, sending, one-click unsubscribe, images you chose to load, links you opened, an update check you asked for: each is recorded in the app's network ledger, which you can open at any time. The build fails if code outside a short list touches the network, so nothing can quietly skip the ledger.",
  },
  {
    icon: NoSignalIcon,
    title: "Nothing behind your back",
    body: "No analytics, no crash reporter, no account, no read receipts. On its own the app connects only to your mail provider. Anything else happens when you ask for it: a message's images, a one-click unsubscribe, or an AI provider you set up yourself (AI is off until you turn it on). Each of those is listed in the network ledger.",
  },
  {
    icon: LockIcon,
    title: "Encrypted on your Mac",
    body: "Your mail is stored in an SQLCipher database, encrypted as a whole file with a key kept in your Keychain. Your password or sign-in token lives in the Keychain too, never in a file.",
  },
  {
    icon: EyeOffIcon,
    title: "Remote images off, trackers gone",
    body: "Messages open with remote content blocked, so a sender cannot tell when you read them. Tracking pixels are removed even when you choose Load Images, and web pages are never fetched in the background.",
  },
  {
    icon: LinkIcon,
    title: "Links without the tracking",
    body: "Tracking parameters such as utm_ and mailing-list click IDs are stripped from links before they reach your browser.",
  },
  {
    icon: BoxIcon,
    title: "Sandboxed, with four permissions",
    body: "Network as a client, a listener bound to your own Mac for the sign-in redirect, and access only to files you pick: to attach, or to save an attachment. Nothing more is in the signed app, and the release is checked for exactly that set.",
  },
];

const LEDGER = [
  // Details are the app's own wording (NetworkLedger callers); hosts are made up.
  { time: "09:41:07", what: "Sign in and sync", host: "imap.mail.example", port: "993", lock: true },
  { time: "09:41:08", what: "Push for INBOX (IDLE, reconnects as needed)", host: "imap.mail.example", port: "993", lock: true },
  { time: "09:44:52", what: "Send to 1 recipient", host: "smtp.mail.example", port: "465", lock: true },
  { time: "10:02:13", what: "Images in \u201cThe autumn issue\u201d", host: "cdn.papier.example", port: "", lock: false },
  { time: "10:05:40", what: "Link clicked in a message", host: "papier.example", port: "", lock: true },
];

function LedgerMock() {
  return (
    <div
      role="img"
      aria-label="The network ledger: a list of times, what happened (sign in and sync, push for INBOX, a message sent, images loaded in one newsletter, a link clicked), and the host each one went to."
      className="pane overflow-hidden rounded-[16px] text-left"
    >
      <div className="flex items-center justify-between border-b px-4 py-3">
        <span className="type-headline text-[14px]">Network activity</span>
        <span className="text-[11px] text-ink-tertiary">Kept on this Mac for 30 days</span>
      </div>
      <ul className="divide-y font-mono text-[11.5px]">
        {LEDGER.map((e) => (
          <li key={e.time} className="grid grid-cols-[64px_1fr] gap-x-3 px-4 py-2.5 sm:grid-cols-[64px_1fr_auto]">
            <span className="text-ink-tertiary tabular-nums">{e.time}</span>
            <span className="truncate font-sans text-[12.5px]">{e.what}</span>
            <span className="col-start-2 truncate text-ink-secondary sm:col-start-auto">
              {e.lock && <LockIcon className="mr-1 inline h-3 w-3 -translate-y-px text-[#2ba36b]" />}
              {e.host}{e.port && `:${e.port}`}
            </span>
          </li>
        ))}
      </ul>
    </div>
  );
}

export default function Privacy() {
  return (
    <section id="privacy" className="py-24">
      <div className="mx-auto max-w-[1080px] px-5">
        <div className="grid items-center gap-12 lg:grid-cols-[1fr_440px]">
          <div>
            <p className="type-eyebrow text-[13px] text-accent uppercase">Privacy you can check</p>
            <h2 className="type-display mt-3 max-w-[18ch] text-[clamp(2rem,4.5vw,3rem)]">
              Don&apos;t take our word for it. Read the ledger.
            </h2>
            <p className="type-body mt-5 max-w-[52ch] text-[18px] text-ink-secondary">
              Every mail app says it respects your privacy. Spider Mail shows you: where it connected,
              when, and why, kept on your Mac for 30 days.
              {SOURCE_URL && (
                <>
                  {" "}And the code is open, so you can check how it is built.{" "}
                  <a href={SOURCE_URL} className="text-accent hover:underline">Read the source &rsaquo;</a>
                </>
              )}
            </p>
          </div>
          <LedgerMock />
        </div>

        <ul className="mt-16 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
          {CLAIMS.map((c) => (
            <li key={c.title} className="rounded-[18px] border bg-canvas-alt p-6">
              <c.icon className="h-7 w-7 text-accent" />
              <h3 className="type-headline mt-4 text-[17px]">{c.title}</h3>
              <p className="type-body mt-2 text-[14px] text-ink-secondary">{c.body}</p>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}
