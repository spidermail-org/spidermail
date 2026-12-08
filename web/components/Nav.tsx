import Link from "next/link";

import { DOWNLOADS_OPEN } from "@/lib/site";

import { MarkIcon } from "./icons";

const LINKS = [
  { href: "/#privacy", label: "Privacy" },
  { href: "/#features", label: "Features" },
  { href: "/pricing", label: "Pricing" },
  { href: "/#faq", label: "FAQ" },
  { href: "/#specs", label: "Requirements" },
];

/* A floating bar. Server-rendered and static: no scroll listener, so the page works the same with
   JavaScript off. It is fixed, so each page leaves room for it at the top. */
export default function Nav() {
  return (
    <header className="pointer-events-none fixed inset-x-0 top-3 z-50 flex justify-center px-3">
      <nav
        className="pointer-events-auto flex h-[52px] w-full max-w-[640px] items-center gap-1 rounded-full border border-line py-1.5 pr-1.5 pl-2 shadow-[0_8px_30px_-10px_rgba(0,0,0,0.35)] backdrop-blur-xl backdrop-saturate-150 sm:w-auto sm:max-w-none"
        style={{ background: "var(--nav)" }}
      >
        <Link href="/" className="type-headline flex items-center gap-2 pr-3 text-[15px] whitespace-nowrap">
          <MarkIcon className="h-[30px] w-[30px] text-[#6b4ee6]" />
          Spider Mail
        </Link>
        <ul className="hidden items-center sm:flex">
          {LINKS.map((l) => (
            <li key={l.href}>
              <a href={l.href} className="rounded-full px-3 py-2 text-[13.5px] text-ink-secondary transition-colors hover:text-ink">{l.label}</a>
            </li>
          ))}
        </ul>
        {DOWNLOADS_OPEN ? (
          <a href="/download" className="btn btn-primary ml-auto h-full px-4 text-[13.5px] sm:ml-2">Download</a>
        ) : (
          <Link href="/#download" className="btn btn-primary ml-auto h-full px-4 text-[13.5px] sm:ml-2">Coming soon</Link>
        )}
      </nav>
    </header>
  );
}
