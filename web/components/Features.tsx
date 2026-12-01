import { BubblesIcon, ClockIcon, InboxesIcon, KeyboardIcon, ReplyIcon, SearchIcon, TabsIcon, UndoIcon, UnsubscribeIcon } from "./icons";

/* Only what the app does today. Each line maps to something built and tested (see CLAUDE.md). */
const FEATURES = [
  { icon: BubblesIcon, title: "Conversations read like chat", body: "Replies line up as bubbles, yours on the right, with the quoted history folded away. Threads are joined by message IDs, never guessed from subjects." },
  { icon: TabsIcon, title: "Primary, Updates, Promos", body: "Sorted on your Mac from the message headers. A person writing to you always lands in Primary, and moving a sender once teaches the app for good." },
  { icon: ReplyIcon, title: "To Reply", body: "Conversations from the last two weeks where someone asked you something and the last word is not yours yet." },
  { icon: ClockIcon, title: "Snooze", body: "Later today, tomorrow, the weekend or next week. The message comes back to its folder, unread, while Spider Mail is open." },
  { icon: UndoIcon, title: "Undo Send, and undo everything else", body: "Ten seconds to take a message back. Archive, delete and move wait ten seconds too (you can set 5 to 60), so undo is real, not a second request to the server." },
  { icon: InboxesIcon, title: "All your accounts in one inbox", body: "Gmail and any IMAP account side by side, in one All inboxes view or one at a time. Drafts are kept on your server too, so they are there on your other devices." },
  { icon: SearchIcon, title: "Search that reaches the server", body: "Instant results from mail on this Mac, then your server is searched for older mail that was never downloaded." },
  { icon: UnsubscribeIcon, title: "Unsubscribe in one click", body: "Using the standard one-click method where a sender supports it, and a warning before any unsubscribe page opens in your browser." },
  { icon: KeyboardIcon, title: "Built for the keyboard", body: "j and k to move, and Gmail-style keys for archive, reply and the rest, without ever firing while you type." },
];

export default function Features() {
  return (
    <section id="features" className="bg-canvas-alt py-24">
      <div className="mx-auto max-w-[1080px] px-5">
        <p className="type-eyebrow text-[13px] text-accent uppercase">The mail client part</p>
        <h2 className="type-display mt-3 max-w-[20ch] text-[clamp(2rem,4.5vw,3rem)]">Private, and pleasant to use.</h2>
        <ul className="mt-12 grid gap-x-10 gap-y-10 sm:grid-cols-2 lg:grid-cols-3">
          {FEATURES.map((f) => (
            <li key={f.title}>
              <f.icon className="h-7 w-7 text-accent" />
              <h3 className="type-headline mt-3 text-[17px]">{f.title}</h3>
              <p className="type-body mt-1.5 text-[14.5px] text-ink-secondary">{f.body}</p>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}
