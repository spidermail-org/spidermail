import Link from "next/link";

import { SOURCE_URL } from "@/lib/site";

import { MarkIcon } from "./icons";

const COLUMNS = [
  { title: "Product", links: [["/#privacy", "Privacy"], ["/#features", "Features"], ["/#more", "Terminal, AI and agents"], ["/pricing", "Pricing"], ["/#download", "Download"]] },
  { title: "Details", links: [["/#specs", "Requirements"], ["/#faq", "FAQ"], ["/license", "Find your licence key"], ["/privacy", "Privacy policy"], ["/terms", "Terms"], ["/refund", "Refund policy"]] },
];

export default function Footer() {
  return (
    <footer className="border-t border-line py-14">
      <div className="mx-auto grid max-w-[1120px] gap-10 px-5 sm:grid-cols-[1.4fr_1fr_1fr]">
        <div>
          <Link href="/" className="type-headline flex items-center gap-2 text-[15px]">
            <MarkIcon className="h-7 w-7 text-[#6b4ee6]" />
            Spider Mail
          </Link>
          <p className="type-body mt-4 max-w-[34ch] text-[13.5px] text-ink-secondary">
            A private mail app for the Mac. A one-time purchase; the source is under GPL-3.0.
          </p>
          <p className="type-body mt-4 max-w-[34ch] text-[13px] text-ink-tertiary">
            The app has no analytics. This website sets no cookies and counts visits with Webyz. Paddle&apos;s checkout loads only when you press Buy on the pricing page.
          </p>
        </div>
        {COLUMNS.map((c) => (
          <nav key={c.title} aria-label={c.title}>
            <h2 className="text-[13px] font-semibold">{c.title}</h2>
            <ul className="mt-4 space-y-2.5 text-[13.5px] text-ink-secondary">
              {c.links.map(([href, label]) => (
                <li key={href}><a href={href} className="hover:text-ink">{label}</a></li>
              ))}
              {c.title === "Details" && SOURCE_URL && <li><a href={SOURCE_URL} className="hover:text-ink">Source code</a></li>}
            </ul>
          </nav>
        ))}
        <p className="border-t border-line pt-6 text-[11.5px] text-ink-tertiary sm:col-span-3">
          Mac and macOS are trademarks of Apple Inc. Gmail is a trademark of Google LLC. Spider Mail is not affiliated with either.
        </p>
      </div>
    </footer>
  );
}
