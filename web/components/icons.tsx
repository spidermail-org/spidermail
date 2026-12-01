/* Original line glyphs on a 24pt grid, drawn to sit beside the SF Symbols the app uses
   (SF Symbols cannot be shipped on the web). */
type IconProps = { className?: string };

const base = {
  viewBox: "0 0 24 24",
  fill: "none",
  stroke: "currentColor",
  strokeWidth: 1.6,
  strokeLinecap: "round" as const,
  strokeLinejoin: "round" as const,
};

/** The mark: an envelope whose flap is a web strand meeting at one point. */
/** The app icon's small drawing (design/icon/make-icon.py, icon-small.svg): tile in the current colour. */
export function MarkIcon({ className }: IconProps) {
  const pen = { fill: "none", stroke: "#fff", strokeLinecap: "round", strokeLinejoin: "round" } as const;
  return (
    <svg viewBox="100 100 824 824" className={className} aria-hidden>
      <rect x="100" y="100" width="824" height="824" rx="186" fill="currentColor" />
      <rect x="257" y="337" width="510" height="350" rx="72" {...pen} strokeWidth="54" />
      <path d="M270 392 L512 596 L754 392" {...pen} strokeWidth="54" />
      <path d="M512 337 L512 596 M382 486.4 Q456.1 475.8 512 426 Q567.9 475.8 642 486.4" {...pen} strokeWidth="38" />
    </svg>
  );
}

export function LedgerIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><rect x="4" y="3" width="16" height="18" rx="2.5" /><path d="M8 8h8M8 12h8M8 16h5" /></svg>);
}
export function LockIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><rect x="5" y="10.5" width="14" height="10" rx="2.5" /><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5" /></svg>);
}
export function EyeOffIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M3 12s3.5-6 9-6c1.6 0 3 .5 4.2 1.2M21 12s-3.5 6-9 6c-1.6 0-3-.5-4.2-1.2" /><path d="M9.9 14.1a3 3 0 0 1 4.2-4.2" /><path d="M4 20 20 4" /></svg>);
}
export function LinkIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1" /><path d="M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1" /></svg>);
}
export function BoxIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M12 3 20 7.5v9L12 21l-8-4.5v-9z" /><path d="M4 7.5 12 12l8-4.5M12 12v9" /></svg>);
}
export function NoSignalIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M5 12.5a10 10 0 0 1 3-2M19 12.5a10 10 0 0 0-5.5-2.9M8.5 16a5 5 0 0 1 7 0" /><circle cx="12" cy="19.5" r="0.8" fill="currentColor" stroke="none" /><path d="M4 4l16 16" /></svg>);
}
export function BubblesIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M4 6.5A2.5 2.5 0 0 1 6.5 4h7A2.5 2.5 0 0 1 16 6.5v4a2.5 2.5 0 0 1-2.5 2.5H9l-3 2.5V13H6.5A2.5 2.5 0 0 1 4 10.5z" /><path d="M18 9h.5A1.5 1.5 0 0 1 20 10.5v4a1.5 1.5 0 0 1-1.5 1.5H18v2.5L15 16h-3" /></svg>);
}
export function TabsIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><rect x="3" y="5" width="18" height="14" rx="2.5" /><path d="M3 9.5h18M9 5v4.5M15 5v4.5" /></svg>);
}
export function ReplyIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M9 7 4 12l5 5" /><path d="M4 12h10a6 6 0 0 1 6 6" /></svg>);
}
export function ClockIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><circle cx="12" cy="12" r="8.5" /><path d="M12 7.5V12l3 2" /></svg>);
}
export function UndoIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M8 5 4 9l4 4" /><path d="M4 9h10a5 5 0 0 1 0 10h-3" /></svg>);
}
export function SearchIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><circle cx="11" cy="11" r="6.5" /><path d="m16 16 4 4" /></svg>);
}
export function InboxesIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M3 13.5 5.5 6h13l2.5 7.5V18a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z" /><path d="M3 13.5h5l1.5 2.5h5l1.5-2.5h5" /></svg>);
}
export function UnsubscribeIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><rect x="3" y="5.5" width="18" height="13" rx="2.5" /><path d="m3.5 7 8.5 6 8.5-6" /><path d="M15 15.5l4 4M19 15.5l-4 4" /></svg>);
}
export function KeyboardIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><rect x="2.5" y="6" width="19" height="12" rx="2.5" /><path d="M6 10h.01M9 10h.01M12 10h.01M15 10h.01M18 10h.01M8 14h8" /></svg>);
}
export function DownloadIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M12 4v11M7.5 10.5 12 15l4.5-4.5M5 19.5h14" /></svg>);
}
export function ArrowDownIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M12 5v14M6.5 13.5 12 19l5.5-5.5" /></svg>);
}
export function PlusIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M12 5v14M5 12h14" /></svg>);
}
export function CheckIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="m5 12.5 4.5 4.5L19 7.5" /></svg>);
}
export function CrossIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="m6.5 6.5 11 11M17.5 6.5l-11 11" /></svg>);
}
export function TerminalIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><rect x="3" y="4.5" width="18" height="15" rx="2.5" /><path d="m7 9.5 3 2.5-3 2.5M12.5 15h4" /></svg>);
}
export function SparkIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><path d="M11 4l1.6 4.4L17 10l-4.4 1.6L11 16l-1.6-4.4L5 10l4.4-1.6z" /><path d="M18 15.5l.7 1.8 1.8.7-1.8.7-.7 1.8-.7-1.8-1.8-.7 1.8-.7z" /></svg>);
}
export function AgentIcon({ className }: IconProps) {
  return (<svg {...base} className={className} aria-hidden><rect x="4.5" y="8" width="15" height="11" rx="3" /><path d="M12 8V4.5M9.5 13h.01M14.5 13h.01M2.5 12.5v3M21.5 12.5v3" /></svg>);
}
