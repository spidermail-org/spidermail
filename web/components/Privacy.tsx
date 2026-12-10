import type { ReactNode } from "react";

import { SOURCE_URL } from "@/lib/site";

import { BoxIcon, CheckIcon, CrossIcon, EyeOffIcon, LedgerIcon, LinkIcon, LockIcon, NoSignalIcon } from "./icons";
import SectionHeader from "./SectionHeader";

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
    body: "No analytics, no crash reporter, no account, no read receipts. On its own the app connects only to your mail provider. Anything else happens when you ask for it or switch it on: a message's images, a one-click unsubscribe, or an AI provider you set up yourself (AI is off until you turn it on). Each of those is listed in the network ledger.",
  },
  {
    icon: LockIcon,
    title: "Encrypted on your Mac",
    body: "Your mail is stored in an SQLCipher database, encrypted as a whole file with a key kept in your Keychain. Your password or sign-in token lives in the Keychain too, never in a file.",
  },
  {
    icon: EyeOffIcon,
    title: "Remote images off, trackers gone",
    body: "Messages open with remote content blocked unless you change that in Settings, so a sender cannot tell when you read them. Tracking pixels are removed even when you choose Load Images, and web pages are never fetched in the background.",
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
      <div className="flex items-center justify-between gap-3 border-b px-4 py-3">
        <span className="flex shrink-0 items-center gap-2">
          <span className="flex gap-1.5">
            <span className="h-2.5 w-2.5 rounded-full bg-[#ff5f57]" />
            <span className="h-2.5 w-2.5 rounded-full bg-[#febc2e]" />
            <span className="h-2.5 w-2.5 rounded-full bg-[#28c840]" />
          </span>
          <span className="type-headline ml-2 text-[13.5px] whitespace-nowrap">Network Activity</span>
        </span>
        <span className="truncate text-[11px] text-ink-tertiary">Kept on this Mac for 30 days</span>
      </div>
      <ul className="divide-y font-mono text-[11.5px]">
        {LEDGER.map((e) => (
          <li key={e.time} className="grid grid-cols-[64px_1fr] gap-x-3 px-4 py-2.5 sm:grid-cols-[64px_1fr_auto]">
            <span className="text-ink-tertiary tabular-nums">{e.time}</span>
            <span className="truncate font-sans text-[12.5px]">{e.what}</span>
            <span className="col-start-2 truncate text-ink-secondary sm:col-start-auto">
              {e.lock && <LockIcon className="mr-1 inline h-3 w-3 -translate-y-px text-ok" />}
              {e.host}{e.port && `:${e.port}`}
            </span>
          </li>
        ))}
      </ul>
    </div>
  );
}

/* Small drawings, one per claim. Nothing in them is a screenshot. */

function AbsentDrawing() {
  return (
    <ul className="flex flex-wrap gap-2">
      {["Analytics", "Crash reporter", "Account", "Read receipts", "Update pings"].map((x) => (
        <li key={x} className="flex items-center gap-1.5 rounded-full border border-line bg-surface px-3 py-1.5 text-[12.5px] text-ink-tertiary">
          <CrossIcon className="h-3.5 w-3.5 text-[#e5484d]" />
          <span className="line-through decoration-ink-tertiary/60">{x}</span>
        </li>
      ))}
    </ul>
  );
}

function CipherDrawing() {
  // Made-up bytes, to show what the file looks like without the key.
  const rows = ["9f 3a c1 07 5e b2 48 d0 6c 11 e7 2b", "40 d8 7a 9e 03 f5 1c a6 b9 52 0d 77", "e2 64 8b 3f c0 19 a5 7d 2e f1 86 5a"];
  return (
    <div>
      <div className="rounded-[10px] border border-line bg-surface px-3.5 py-3 font-mono text-[11.5px] leading-[1.7] text-ink-tertiary">
        {rows.map((r) => <div key={r} className="truncate">{r}</div>)}
      </div>
      <div className="mt-3 flex items-center gap-2 text-[12.5px] text-ink-secondary">
        <LockIcon className="h-4 w-4 text-ok" />
        Key kept in your Mac&apos;s Keychain
      </div>
    </div>
  );
}

function ImagesDrawing() {
  return (
    <div className="rounded-[10px] border border-line bg-surface p-3">
      <div className="h-2 w-2/3 rounded-full bg-ink-tertiary/30" />
      <div className="mt-2 h-2 w-1/2 rounded-full bg-ink-tertiary/20" />
      <div className="mt-3 flex h-[58px] items-center justify-center rounded-[8px] border border-dashed border-line text-ink-tertiary">
        <EyeOffIcon className="h-5 w-5" />
      </div>
      <div className="mt-3 flex justify-end">
        <span className="rounded-full bg-selection px-3 py-1 text-[11.5px] font-medium text-accent">Load Images</span>
      </div>
    </div>
  );
}

function LinkDrawing() {
  return (
    <div className="space-y-2 font-mono text-[11.5px]">
      <div className="rounded-[10px] border border-line bg-surface px-3.5 py-2.5 break-all text-ink-tertiary">
        papier.example/autumn<span className="text-[#e5484d] line-through">?utm_source=news</span>
      </div>
      <div className="flex items-center gap-2 truncate rounded-[10px] border border-line bg-surface px-3.5 py-2.5">
        <CheckIcon className="h-3.5 w-3.5 shrink-0 text-ok" />
        papier.example/autumn
      </div>
    </div>
  );
}

function SandboxDrawing() {
  // The four entitlements dev/release.sh allows, in plain words.
  const items = ["App Sandbox", "Outgoing connections", "Sign-in listener on this Mac", "Files you choose"];
  return (
    <ul className="grid gap-2 sm:grid-cols-2">
      {items.map((x) => (
        <li key={x} className="flex items-center gap-2 rounded-[10px] border border-line bg-surface px-3.5 py-2.5 text-[13px]">
          <CheckIcon className="h-4 w-4 shrink-0 text-ok" />
          {x}
        </li>
      ))}
    </ul>
  );
}

function Claim({ index, className = "", children }: { index: number; className?: string; children?: ReactNode }) {
  const c = CLAIMS[index];
  return (
    <li className={`tile flex flex-col p-6 sm:p-7 ${className}`}>
      <c.icon className="h-7 w-7 text-accent" />
      <h3 className="type-headline mt-4 text-[18px]">{c.title}</h3>
      <p className="type-body mt-2 text-[14.5px] text-ink-secondary">{c.body}</p>
      {children && <div className="mt-auto pt-6"><div className="inset p-4 sm:p-5">{children}</div></div>}
    </li>
  );
}

export default function Privacy() {
  const ledger = CLAIMS[0];
  return (
    <section id="privacy" className="py-28">
      <div className="mx-auto max-w-[1120px] px-5">
        <SectionHeader eyebrow="Privacy you can check" title="Don&apos;t take our word for it." muted="Read the ledger.">
          Every mail app says it respects your privacy. Spider Mail shows you: where it connected,
          when, and why, kept on your Mac for 30 days.
          {SOURCE_URL && (
            <>
              {" "}And the code is open, so you can check how it is built.{" "}
              <a href={SOURCE_URL} className="text-accent hover:underline">Read the source &rsaquo;</a>
            </>
          )}
        </SectionHeader>

        <ul className="mt-16 grid grid-cols-1 gap-4 lg:grid-cols-3">
          <li className="tile grid items-center gap-8 p-6 sm:p-8 lg:col-span-3 lg:grid-cols-[1fr_1.15fr]">
            <div>
              <ledger.icon className="h-7 w-7 text-accent" />
              <h3 className="type-headline mt-4 text-[22px]">{ledger.title}</h3>
              <p className="type-body mt-3 text-[15px] text-ink-secondary">{ledger.body}</p>
            </div>
            <div className="inset p-3 sm:p-5"><LedgerMock /></div>
          </li>
          <Claim index={1}><AbsentDrawing /></Claim>
          <Claim index={2}><CipherDrawing /></Claim>
          <Claim index={3}><ImagesDrawing /></Claim>
          <Claim index={4}><LinkDrawing /></Claim>
          <Claim index={5} className="lg:col-span-2"><SandboxDrawing /></Claim>
        </ul>
      </div>
    </section>
  );
}
