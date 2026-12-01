import type { ReactNode } from "react";

/** Centred section heading: a small label, a two-tone headline (the second part muted), a line of text. */
export default function SectionHeader({ eyebrow, title, muted, children }: { eyebrow: string; title: string; muted?: string; children?: ReactNode }) {
  return (
    <div className="mx-auto max-w-[760px] text-center">
      <p className="type-eyebrow text-accent">{eyebrow}</p>
      <h2 className="type-display mt-4 text-[clamp(2rem,4.6vw,3.25rem)] text-balance">
        {title}
        {muted && <span className="text-ink-tertiary"> {muted}</span>}
      </h2>
      {children && <p className="type-body mx-auto mt-5 max-w-[56ch] text-[17px] text-ink-secondary text-pretty">{children}</p>}
    </div>
  );
}
