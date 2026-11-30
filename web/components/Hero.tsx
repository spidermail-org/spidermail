import type { Release } from "@/lib/releases";
import { formatSize } from "@/lib/releases";

import AppMock from "./AppMock";
import DownloadButton from "./DownloadButton";

export default function Hero({ release }: { release: Release | null }) {
  return (
    <section className="wash relative isolate overflow-hidden pt-20 pb-20 sm:pt-24">
      <div className="mx-auto max-w-[1080px] px-5 text-center">
        <p className="type-eyebrow text-[13px] text-accent uppercase">Mail for macOS</p>
        <h1 className="type-display mx-auto mt-3 max-w-[16ch] text-[clamp(2.4rem,6vw,4.25rem)]">
          Email that keeps to itself.
        </h1>
        <p className="type-body mx-auto mt-5 max-w-[50ch] text-[18px] text-ink-secondary sm:text-[20px]">
          A native Mac mail client that talks to your mail server and nothing else. Your mail is
          encrypted on disk, and the app shows you every connection it makes.
        </p>
        <div className="mt-8 flex flex-wrap items-center justify-center gap-4">
          <DownloadButton large />
          <a href="#privacy" className="type-body text-[17px] text-accent hover:underline">
            How it stays private &rsaquo;
          </a>
        </div>
        <p className="type-body mt-4 text-[12.5px] text-ink-tertiary">
          {release
            ? `Version ${release.version} · ${formatSize(release.size)} · macOS ${release.minimumSystem} or later · Free`
            : "Free. Requires macOS 15 or later."}
        </p>
        <div className="mx-auto mt-14 max-w-[980px]">
          <AppMock />
        </div>
      </div>
    </section>
  );
}
