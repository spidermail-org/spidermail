import Link from "next/link";

import { SOURCE_URL } from "@/lib/site";

export default function Footer() {
  return (
    <footer className="border-t bg-canvas-alt py-10">
      <div className="mx-auto flex max-w-[1080px] flex-wrap items-center gap-x-6 gap-y-2 px-5 text-[12.5px] text-ink-tertiary">
        <span>Spider Mail · GPL-3.0</span>
        {SOURCE_URL && <a href={SOURCE_URL} className="hover:text-ink">Source code</a>}
        <Link href="/#specs" className="hover:text-ink">Requirements</Link>
        <Link href="/privacy" className="hover:text-ink">Privacy policy</Link>
        <span className="basis-full pt-2 sm:basis-auto sm:pt-0 sm:ml-auto">
          This site sets no cookies and loads nothing from any other server.
        </span>
        <span className="basis-full pt-1 text-[11.5px]">
          Mac and macOS are trademarks of Apple Inc. Gmail is a trademark of Google LLC. Spider Mail is not affiliated with either.
        </span>
      </div>
    </footer>
  );
}
