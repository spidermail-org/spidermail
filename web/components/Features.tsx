import type { ReactNode } from "react";

import { BubblesIcon, ClockIcon, InboxesIcon, KeyboardIcon, ReplyIcon, SearchIcon, TabsIcon, UndoIcon, UnsubscribeIcon } from "./icons";
import SectionHeader from "./SectionHeader";

/* Only what the app does today. Each line maps to something built and tested (see CLAUDE.md). */
const F = {
  chat: { icon: BubblesIcon, title: "Conversations read like chat", body: "Replies line up as bubbles, yours on the right, with the quoted history folded away. Threads are joined by message IDs, never guessed from subjects." },
  tabs: { icon: TabsIcon, title: "Primary, Updates, Promos", body: "Gmail accounts keep Gmail's own tabs, Social and Forums included. Other accounts are sorted on your Mac from the message headers, where a person writing to you always lands in Primary. Moving a sender once teaches the app for good." },
  reply: { icon: ReplyIcon, title: "To Reply", body: "Conversations from the last two weeks where someone asked you something and the last word is not yours yet." },
  snooze: { icon: ClockIcon, title: "Snooze", body: "Later today, tomorrow, the weekend or next week. The message comes back to its folder, unread, while Spider Mail is open." },
  undo: { icon: UndoIcon, title: "Undo Send, and undo everything else", body: "Ten seconds to take a message back. Archive, delete and move wait ten seconds too (you can set 5 to 60), so undo is real, not a second request to the server." },
  inboxes: { icon: InboxesIcon, title: "All your accounts in one inbox", body: "Gmail and any IMAP account side by side, in one All inboxes view or one at a time. Drafts are kept on your server too, so they are there on your other devices." },
  search: { icon: SearchIcon, title: "Search that reaches the server", body: "Instant results from mail on this Mac, then your server is searched for older mail that was never downloaded." },
  unsubscribe: { icon: UnsubscribeIcon, title: "Unsubscribe in one click", body: "An Unsubscribe button sits at the top of mail from mailing lists. It uses the standard one-click method where a sender supports it, and warns you before any unsubscribe page opens in your browser." },
  keys: { icon: KeyboardIcon, title: "Built for the keyboard", body: "j and k to move, and Gmail-style keys for archive, reply and the rest, without ever firing while you type." },
};

/* The list's own keys (MessageListView.handleKey). */
const KEYS = [
  ["j", "next"], ["k", "previous"], ["e", "archive"], ["#", "trash"], ["s", "flag"], ["r", "reply"],
  ["a", "reply all"], ["f", "forward"], ["c", "compose"], ["/", "search"], ["z", "undo"],
];

function Card({ f, className = "", children }: { f: (typeof F)[keyof typeof F]; className?: string; children?: ReactNode }) {
  return (
    <li className={`tile flex flex-col p-6 sm:p-7 ${className}`}>
      <f.icon className="h-7 w-7 text-accent" />
      <h3 className="type-headline mt-4 text-[18px]">{f.title}</h3>
      <p className="type-body mt-2 max-w-[52ch] text-[14.5px] text-ink-secondary">{f.body}</p>
      {children && <div className="mt-auto pt-6"><div className="inset p-4 sm:p-5">{children}</div></div>}
    </li>
  );
}

function ChatDrawing() {
  return (
    <div className="flex flex-col gap-2 text-[12.5px] leading-snug">
      <p className="max-w-[78%] self-start rounded-[16px] rounded-bl-[6px] bg-bubble-theirs px-3.5 py-2">Anyone up for a long one on Saturday?</p>
      <p className="max-w-[78%] self-end rounded-[16px] rounded-br-[6px] bg-bubble-mine px-3.5 py-2 text-white">In. Can we start at 8?</p>
      <p className="max-w-[78%] self-start rounded-[16px] rounded-bl-[6px] bg-bubble-theirs px-3.5 py-2">Route is up. 84 km, mostly flat.</p>
    </div>
  );
}

function TabsDrawing() {
  const rows = [
    { who: "Elin Lindqvist", what: "Invoice from Northwind", dot: true },
    { who: "Maya Chen", what: "Lease renewal", dot: false },
  ];
  return (
    <div>
      <div className="flex gap-1 text-[12px] font-medium">
        <span className="rounded-[8px] bg-selection px-3 py-1 text-accent">Primary</span>
        <span className="px-3 py-1 text-ink-tertiary">Updates</span>
        <span className="px-3 py-1 text-ink-tertiary">Promos</span>
      </div>
      <ul className="mt-3 space-y-1.5">
        {rows.map((r) => (
          <li key={r.who} className="flex items-center gap-2.5 rounded-[10px] border border-line bg-surface px-3 py-2 text-[12.5px]">
            <span className={`h-1.5 w-1.5 rounded-full ${r.dot ? "bg-accent" : "bg-transparent"}`} />
            <span className="font-semibold">{r.who}</span>
            <span className="truncate text-ink-tertiary">{r.what}</span>
          </li>
        ))}
      </ul>
    </div>
  );
}

function UndoDrawing() {
  return (
    <div className="flex items-center justify-between gap-3 rounded-full border border-line bg-surface py-2 pr-2 pl-4 text-[13px]">
      <span className="flex items-center gap-2.5 text-ink-secondary">
        <span className="font-mono text-[12px] tabular-nums text-ink-tertiary">0:10</span>
        Sending
      </span>
      <span className="rounded-full bg-selection px-3.5 py-1.5 text-[12.5px] font-semibold text-accent">Undo</span>
    </div>
  );
}

/* The four presets, with the app's own labels (SnoozePreset). */
function SnoozeDrawing() {
  return (
    <ul className="flex flex-wrap gap-2 text-[12.5px]">
      {["Later today", "Tomorrow", "This weekend", "Next week"].map((x, i) => (
        <li key={x} className={`rounded-full px-3 py-1.5 ${i === 1 ? "bg-selection font-semibold text-accent" : "border border-line bg-surface text-ink-secondary"}`}>{x}</li>
      ))}
    </ul>
  );
}

function ToReplyDrawing() {
  return (
    <div className="flex items-center gap-2.5 rounded-[10px] border border-line bg-surface px-3 py-2.5 text-[12.5px]">
      <ReplyIcon className="h-4 w-4 shrink-0 text-accent" />
      <span className="font-semibold whitespace-nowrap">Maya Chen</span>
      <span className="truncate text-ink-tertiary">Could you sign page 4 by Friday?</span>
    </div>
  );
}

/* Filters the search field understands (SearchQuery). */
function SearchDrawing() {
  return (
    <div className="flex items-center gap-2 rounded-full border border-line bg-surface px-3.5 py-2 font-mono text-[12px]">
      <SearchIcon className="h-4 w-4 shrink-0 text-ink-tertiary" />
      <span className="truncate"><span className="text-accent">from:</span>maya <span className="text-accent">has:</span>attachment lease</span>
    </div>
  );
}

function KeysDrawing() {
  return (
    <ul className="flex flex-wrap gap-x-4 gap-y-3">
      {KEYS.map(([k, label]) => (
        <li key={k} className="flex items-center gap-2 text-[12.5px] text-ink-secondary">
          <kbd className="kbd">{k}</kbd>
          {label}
        </li>
      ))}
    </ul>
  );
}

export default function Features() {
  return (
    <section id="features" className="py-28">
      <div className="mx-auto max-w-[1120px] px-5">
        <SectionHeader eyebrow="The mail client part" title="Private," muted="and pleasant to use.">
          The privacy is the reason to try it. These are the reasons to keep using it.
        </SectionHeader>
        <ul className="mt-16 grid grid-cols-1 gap-4 lg:grid-cols-6">
          <Card f={F.chat} className="lg:col-span-3"><ChatDrawing /></Card>
          <Card f={F.tabs} className="lg:col-span-3"><TabsDrawing /></Card>
          <Card f={F.undo} className="lg:col-span-2"><UndoDrawing /></Card>
          <Card f={F.reply} className="lg:col-span-2"><ToReplyDrawing /></Card>
          <Card f={F.snooze} className="lg:col-span-2"><SnoozeDrawing /></Card>
          <Card f={F.keys} className="lg:col-span-4"><KeysDrawing /></Card>
          <Card f={F.search} className="lg:col-span-2"><SearchDrawing /></Card>
          <Card f={F.inboxes} className="lg:col-span-3" />
          <Card f={F.unsubscribe} className="lg:col-span-3" />
        </ul>
      </div>
    </section>
  );
}
