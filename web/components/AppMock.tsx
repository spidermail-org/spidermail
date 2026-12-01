/*
 * A drawing of the app's main window (sidebar, conversation list, reader), built from the same
 * colour tokens. Every name, address and message is made up. It is a drawing rather than a
 * screenshot so it can never show somebody's real mail.
 */
const ROWS = [
  { name: "Elin Lindqvist", subject: "Invoice from Northwind", preview: "The invoice for November is attached. Payment terms as before.", time: "9:41", unread: true, color: "#cfe3f7" },
  { name: "Tomas Oliveira", subject: "Re: Saturday ride", preview: "Route is up. 84 km, mostly flat, coffee stop at the lake.", time: "9:12", unread: true, count: 3, color: "#f6d7c3", selected: true },
  { name: "Åsa Björk", subject: "Förslag för tryck, v2", preview: "Second round of the cover. I kept the paper stock you liked.", time: "Mon", color: "#d9f0dd" },
  { name: "Maya Chen", subject: "Lease renewal", preview: "Could you sign page 4 and send it back by Friday?", time: "Mon", flagged: true, color: "#ead9f5" },
  { name: "Ravi Menon", subject: "Photos from the trip", preview: "Uploaded the good ones. The rest are blurry, as promised.", time: "Sun", color: "#f8e5b5" },
];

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
  return (
    <div className="pane hidden w-[170px] shrink-0 flex-col gap-0.5 rounded-[14px] bg-pane-alt p-2.5 md:flex">
      <div className="mb-3 flex gap-1.5 px-1 pt-1">
        <span className="h-2.5 w-2.5 rounded-full bg-[#ff5f57]" />
        <span className="h-2.5 w-2.5 rounded-full bg-[#febc2e]" />
        <span className="h-2.5 w-2.5 rounded-full bg-[#28c840]" />
      </div>
      {item("All inboxes", 2, true)}
      {item("Flagged")}
      {item("To Reply", 1)}
      <div className="my-2 border-t" />
      {item("Personal", 2)}
      {item("Work")}
    </div>
  );
}

function List() {
  return (
    <div className="pane flex w-full min-w-0 flex-col rounded-[14px] sm:w-[290px] sm:shrink-0">
      <div className="flex gap-1 border-b px-3 pt-3 pb-2 text-[11px] font-medium">
        <span className="rounded-full bg-selection px-2.5 py-1 text-accent">Primary</span>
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
                  {r.name}{r.count ? <span className="ml-1 font-normal text-ink-tertiary">{r.count}</span> : null}
                </span>
                <span className="shrink-0 text-[10px] text-ink-tertiary">{r.time}</span>
              </div>
              <div className="flex items-center gap-1 truncate text-[11.5px]">
                {r.unread && <span className="h-1.5 w-1.5 shrink-0 rounded-full bg-accent" />}
                {r.flagged && <span className="h-1.5 w-1.5 shrink-0 rounded-full bg-flag" />}
                <span className="truncate">{r.subject}</span>
              </div>
              <p className="truncate text-[11px] text-ink-tertiary">{r.preview}</p>
            </div>
          </li>
        ))}
      </ul>
    </div>
  );
}

function Reader() {
  const theirs = (text: string, time: string) => (
    <div className="flex max-w-[80%] items-end gap-2">
      <Avatar name="Tomas Oliveira" color="#f6d7c3" size={24} />
      <div>
        <p className="rounded-[16px] rounded-bl-[6px] bg-bubble-theirs px-3.5 py-2 text-[12px] leading-snug">{text}</p>
        <p className="mt-1 pl-1 text-[10px] text-ink-tertiary">{time}</p>
      </div>
    </div>
  );
  const mine = (text: string, time: string) => (
    <div className="ml-auto max-w-[80%] text-right">
      <p className="rounded-[16px] rounded-br-[6px] bg-bubble-mine px-3.5 py-2 text-left text-[12px] leading-snug text-white">{text}</p>
      <p className="mt-1 pr-1 text-[10px] text-ink-tertiary">{time}</p>
    </div>
  );
  return (
    <div className="pane hidden min-w-0 flex-1 flex-col rounded-[14px] sm:flex">
      <div className="border-b px-5 py-3.5">
        <p className="type-headline text-[15px]">Re: Saturday ride</p>
        <p className="text-[11px] text-ink-tertiary">Tomas Oliveira, you · 3 messages</p>
      </div>
      <div className="flex flex-1 flex-col gap-3 px-5 py-4">
        {theirs("Anyone up for a long one on Saturday? Thinking the lake loop.", "Fri 18:20")}
        {mine("In. Can we start at 8 so I am back by lunch?", "Fri 19:02")}
        {theirs("Route is up. 84 km, mostly flat, coffee stop at the lake.", "9:12")}
      </div>
      <div className="m-3 flex items-center justify-between rounded-full bg-field px-4 py-2 text-[11.5px] text-ink-tertiary">
        <span>Reply to Tomas…</span>
        <span className="rounded-full bg-accent px-2.5 py-0.5 text-[11px] font-medium text-white">Send</span>
      </div>
    </div>
  );
}

export default function AppMock() {
  return (
    <div
      role="img"
      aria-label="The Spider Mail window: a sidebar with All inboxes, Flagged and To Reply; a conversation list with Primary, Updates and Promos tabs; and a conversation shown as chat bubbles with a reply field."
      className="app-light wash flex gap-2.5 rounded-[22px] border border-white/60 p-2.5 text-left shadow-[0_40px_100px_-20px_rgba(20,10,60,0.55)] ring-1 ring-black/10"
    >
      <Sidebar />
      <List />
      <Reader />
    </div>
  );
}
