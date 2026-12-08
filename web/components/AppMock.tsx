/*
 * A drawing of the app's main window (sidebar, conversation list, reader), built from the same
 * colour tokens. Every name, address and message is made up. It is a drawing rather than a
 * screenshot so it can never show somebody's real mail.
 */
/*
 * It plays as a short loop (CSS only, no script, off under "reduce motion"): a reply arrives, an
 * answer is typed and sent, the Undo bar runs down, the answer joins the conversation. The demo-*
 * classes and the timeline are in app/globals.css. Without animation it shows the middle state.
 */
type Row = { name: string; subject: string; preview: string; time: string; unread?: boolean; flagged?: boolean; selected?: boolean; live?: boolean; color: string };

const ROWS: Row[] = [
  { name: "Tomas Oliveira", subject: "Re: Saturday ride", preview: "", time: "", live: true, selected: true, color: "#f6d7c3" },
  { name: "Elin Lindqvist", subject: "Invoice from Northwind", preview: "The invoice for November is attached. Payment terms as before.", time: "8:31", unread: true, color: "#cfe3f7" },
  { name: "Åsa Björk", subject: "Förslag för tryck, v2", preview: "Second round of the cover. I kept the paper stock you liked.", time: "Mon", unread: true, color: "#d9f0dd" },
  { name: "Maya Chen", subject: "Lease renewal", preview: "Could you sign page 4 and send it back by Friday?", time: "Mon", flagged: true, color: "#ead9f5" },
  { name: "Ravi Menon", subject: "Photos from the trip", preview: "Uploaded the good ones. The rest are blurry, as promised.", time: "Sun", color: "#f8e5b5" },
  { name: "Jonas Weber", subject: "Dinner on the 14th", preview: "Table is booked for seven. Tell me if that changes.", time: "Sat", color: "#d6ecef" },
];

const ANSWER = "Perfect. See you at 8.";

/** Three texts in one place; the loop shows them in turn (before the reply, after it, after the answer). */
function Swap({ a, b, c, className = "" }: { a: string; b: string; c: string; className?: string }) {
  return (
    <span className={`grid min-w-0 ${className}`}>
      <span className="demo-s1 col-start-1 row-start-1 truncate opacity-0">{a}</span>
      <span className="demo-s2 col-start-1 row-start-1 truncate">{b}</span>
      <span className="demo-s3 col-start-1 row-start-1 truncate opacity-0">{c}</span>
    </span>
  );
}

function Avatar({ name, color, size = 30 }: { name: string; color: string; size?: number }) {
  return (
    <span
      className="flex shrink-0 items-center justify-center rounded-full text-[11px] font-semibold text-[#1d1d1f]/70"
      style={{ width: size, height: size, background: color }}
    >
      {name.split(" ").map((p) => p[0]).join("").slice(0, 2)}
    </span>
  );
}

function Sidebar() {
  const item = (label: string, count?: number, active = false) => (
    <div className={`flex items-center justify-between rounded-[9px] px-2.5 py-1.5 text-[12px] ${active ? "bg-selection font-semibold" : "text-ink-secondary"}`}>
      <span>{label}</span>
      {count ? <span className="font-semibold text-accent tabular-nums">{count}</span> : null}
    </div>
  );
  const label = (text: string) => (
    <p className="px-2.5 pt-3 pb-1 text-[9px] font-semibold tracking-wider text-ink-tertiary uppercase">{text}</p>
  );
  return (
    <div className="pane hidden w-[170px] shrink-0 flex-col gap-0.5 rounded-[14px] bg-pane-alt p-2.5 md:flex">
      <div className="mb-3 flex gap-1.5 px-1 pt-1">
        <span className="h-2.5 w-2.5 rounded-full bg-[#ff5f57]" />
        <span className="h-2.5 w-2.5 rounded-full bg-[#febc2e]" />
        <span className="h-2.5 w-2.5 rounded-full bg-[#28c840]" />
      </div>
      <div className="rounded-[9px] bg-accent py-1.5 text-center text-[12px] font-semibold text-white">New Message</div>
      {label("Mailboxes")}
      {item("All inboxes", 2, true)}
      {item("Flagged")}
      {item("To Reply", 1)}
      {label("Accounts")}
      {item("Personal", 2)}
      {item("Work")}
    </div>
  );
}

function List() {
  return (
    <div className="pane flex w-full min-w-0 flex-col rounded-[14px] sm:w-[290px] sm:shrink-0">
      <div className="flex gap-1 border-b px-3 pt-3 pb-2 text-[11px] font-medium">
        <span className="flex items-center gap-1.5 rounded-[8px] bg-selection px-2.5 py-1 text-accent">
          All <span className="rounded-full bg-accent px-1.5 text-[9.5px] font-semibold text-white">2</span>
        </span>
        <span className="px-2.5 py-1 text-ink-tertiary">Primary</span>
        <span className="px-2.5 py-1 text-ink-tertiary">Updates</span>
        <span className="px-2.5 py-1 text-ink-tertiary">Promos</span>
      </div>
      <ul className="flex flex-col p-1.5">
        {ROWS.map((r) => (
          <li key={r.subject} className={`flex gap-2.5 rounded-[10px] px-2 py-2 ${r.selected ? "bg-selection" : ""}`}>
            <Avatar name={r.name} color={r.color} />
            <div className="min-w-0 flex-1">
              <div className="flex items-baseline justify-between gap-2">
                <span className={`truncate text-[12px] ${r.unread ? "font-semibold" : "font-medium"}`}>
                  {r.name}
                  {r.live && <Swap a="2" b="3" c="4" className="ml-1 inline-grid font-normal text-ink-tertiary" />}
                </span>
                {r.live
                  ? <Swap a="8:47" b="9:12" c="9:14" className="shrink-0 text-right text-[10px] text-ink-tertiary" />
                  : <span className="shrink-0 text-[10px] text-ink-tertiary">{r.time}</span>}
              </div>
              <div className="flex items-center gap-1 truncate text-[11.5px]">
                {r.unread && <span className="h-1.5 w-1.5 shrink-0 rounded-full bg-accent" />}
                {r.flagged && <span className="h-1.5 w-1.5 shrink-0 rounded-full bg-flag" />}
                <span className="truncate">{r.subject}</span>
              </div>
              {r.live
                ? <Swap a="In. Can we start at 8 so I am back by lunch?" b="Route is up. 84 km, mostly flat, coffee stop at the lake." c={ANSWER} className="text-[11px] text-ink-tertiary" />
                : <p className="truncate text-[11px] text-ink-tertiary">{r.preview}</p>}
            </div>
          </li>
        ))}
      </ul>
    </div>
  );
}

function Reader() {
  const theirs = (text: string, time: string, cls = "") => (
    <div className={`flex max-w-[80%] items-end gap-2 ${cls}`}>
      <Avatar name="Tomas Oliveira" color="#f6d7c3" size={24} />
      <div>
        <p className="rounded-[16px] rounded-bl-[6px] bg-bubble-theirs px-3.5 py-2 text-[12px] leading-snug">{text}</p>
        <p className="mt-0.5 pl-1 text-[10px] text-ink-tertiary">{time}</p>
      </div>
    </div>
  );
  const mine = (text: string, time: string, cls = "") => (
    <div className={`ml-auto max-w-[80%] text-right ${cls}`}>
      <p className="rounded-[16px] rounded-br-[6px] bg-bubble-mine px-3.5 py-2 text-left text-[12px] leading-snug text-white">{text}</p>
      <p className="mt-0.5 pr-1 text-[10px] text-ink-tertiary">{time}</p>
    </div>
  );
  return (
    <div className="pane relative hidden min-w-0 flex-1 flex-col rounded-[14px] sm:flex">
      <div className="flex items-center justify-between gap-3 border-b px-5 py-3.5">
        <div className="min-w-0">
          <p className="type-headline truncate text-[15px]">Re: Saturday ride</p>
          <p className="flex gap-1 text-[11px] text-ink-tertiary">
            Tomas Oliveira, you · <Swap a="2 messages" b="3 messages" c="4 messages" />
          </p>
        </div>
        {/* The reader's tool strip: archive, trash, flag, read, snooze, AI, more. Shapes only. */}
        <div aria-hidden className="hidden shrink-0 items-center gap-1 rounded-[9px] bg-field px-1.5 py-1.5 lg:flex">
          {[0, 1, 2, 3, 4, 5, 6].map((i) => (
            <span key={i} className={`h-3.5 w-3.5 rounded-[4px] ${i === 5 ? "bg-accent/60" : "bg-ink-tertiary/35"}`} />
          ))}
        </div>
      </div>
      <div className="flex flex-1 flex-col gap-2.5 px-5 py-4">
        {theirs("Anyone up for a long one on Saturday? Thinking the lake loop.", "8:20")}
        {mine("In. Can we start at 8 so I am back by lunch?", "8:47")}
        {theirs("Route is up. 84 km, mostly flat, coffee stop at the lake.", "9:12", "demo-arrive")}
        {mine(ANSWER, "9:14", "demo-answer opacity-0")}
      </div>
      <div className="relative m-3 h-[34px]">
        <div className="demo-field absolute inset-0 flex items-center justify-between rounded-full bg-field px-4 text-[11.5px]">
          <span className="grid">
            <span className="demo-placeholder col-start-1 row-start-1 text-ink-tertiary">Reply to Tomas…</span>
            <span className="demo-typed col-start-1 row-start-1 whitespace-nowrap [clip-path:inset(0_100%_0_0)]">{ANSWER}</span>
          </span>
          <span className="demo-send rounded-full bg-accent px-2.5 py-0.5 text-[11px] font-medium text-white">Send</span>
        </div>
        <div className="demo-undo absolute inset-0 flex items-center gap-3 rounded-full bg-field px-4 text-[11.5px] opacity-0">
          <span className="text-ink-secondary">Sending</span>
          <span className="h-1 flex-1 overflow-hidden rounded-full bg-selection">
            <span className="demo-drain block h-full origin-left rounded-full bg-accent" />
          </span>
          <span className="rounded-full bg-selection px-2.5 py-0.5 text-[11px] font-semibold text-accent">Undo</span>
        </div>
      </div>
      <svg aria-hidden viewBox="0 0 24 24" className="demo-cursor pointer-events-none absolute h-6 w-6 opacity-0 drop-shadow-[0_2px_3px_rgba(0,0,0,0.35)]" style={{ left: "60%", bottom: "50%" }}>
        <path d="M5 3l14 8.5-6.2 1.3L9.6 19z" fill="#111" stroke="#fff" strokeWidth="1.4" strokeLinejoin="round" />
      </svg>
    </div>
  );
}

export default function AppMock() {
  return (
    <div
      role="img"
      aria-label="The Spider Mail window: a sidebar with All inboxes, Flagged and To Reply; a New Message button; a conversation list with All, Primary, Updates and Promos tabs; and a conversation shown as chat bubbles with a reply field. It plays a short loop: a reply arrives, an answer is typed and sent, an Undo bar runs down, and the answer joins the conversation."
      className="app-light wash flex gap-2.5 demo-window rounded-[22px] border border-white/60 p-2.5 text-left shadow-[0_40px_100px_-20px_rgba(20,10,60,0.55)] ring-1 ring-black/10"
    >
      <Sidebar />
      <List />
      <Reader />
    </div>
  );
}
