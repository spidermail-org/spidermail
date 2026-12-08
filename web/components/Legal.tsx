import type { ReactNode } from "react";

/* Shared pieces of the plain-text pages: /privacy, /terms and /refund. */

/*
  A contact line as raw HTML, only so it can carry Cloudflare's email_off comments: without them
  Cloudflare's email obfuscation rewrites the address and injects a script into the page, and this
  site promises to load none. React cannot emit comments, hence the string. The address is escaped.
*/
export function contactLine(email: string, lead = "Questions:"): string {
  const safe = email.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
  return `${lead} <!--email_off--><a href="mailto:${safe}" class="text-accent hover:underline">${safe}</a><!--/email_off-->`;
}

export function Section({ id, title, children }: { id: string; title: string; children: ReactNode }) {
  return (
    <section id={id} className="mt-12">
      <h2 className="type-headline text-[20px]">{title}</h2>
      <div className="type-body mt-3 space-y-3 text-[15.5px] leading-[1.6] text-ink-secondary">{children}</div>
    </section>
  );
}

export function List({ children }: { children: ReactNode }) {
  return <ul className="list-disc space-y-2 pl-5">{children}</ul>;
}
