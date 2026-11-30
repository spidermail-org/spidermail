import Link from "next/link";

import { MarkIcon } from "./icons";

const LINKS = [
  { href: "/#privacy", label: "Privacy" },
  { href: "/#features", label: "Features" },
  { href: "/#specs", label: "Requirements" },
];

/* Server-rendered and static: no scroll listener, so the page works the same with JavaScript off. */
export default function Nav() {
  return (
    <header className="sticky top-0 z-50 border-b bg-canvas/80 backdrop-blur-xl backdrop-saturate-150">
      <nav className="mx-auto flex h-12 max-w-[1080px] items-center gap-6 px-5">
        <Link href="/" className="type-headline flex items-center gap-2 text-[15px] whitespace-nowrap">
          <MarkIcon className="h-[22px] w-[22px] text-accent" />
          Spider Mail
        </Link>
        <ul className="hidden flex-1 items-center justify-end gap-7 sm:flex">
          {LINKS.map((l) => (
            <li key={l.href}>
              <a href={l.href} className="text-[13px] text-ink-secondary transition-colors hover:text-ink">{l.label}</a>
            </li>
          ))}
        </ul>
        <a href="/download" className="ml-auto rounded-full bg-accent px-3.5 py-1.5 text-[13px] font-medium text-white transition-colors hover:bg-accent-hover sm:ml-0">
          Download
        </a>
      </nav>
    </header>
  );
}
