import type { Release } from "@/lib/releases";
import { formatSize } from "@/lib/releases";

import AppMock from "./AppMock";
import DownloadButton from "./DownloadButton";
import { ArrowDownIcon, MarkIcon } from "./icons";
import WebBackdrop from "./WebBackdrop";

/* Numbers the code backs: no telemetry code exists, dev/release.sh audits the four entitlements,
   the ledger keeps 30 days, Undo Send waits ten seconds. */
const FACTS = [
  { n: "0", label: "analytics, crash reports or accounts in the app" },
  { n: "4", label: "sandbox permissions, checked on every release" },
  { n: "30", label: "days of connection history, kept on your Mac" },
  { n: "10 s", label: "to take back a message you sent" },
];

export default function Hero({ release }: { release: Release | null }) {
  return (
    <section className="stage relative isolate overflow-hidden pt-32 sm:pt-40">
      <WebBackdrop />
      <div className="mx-auto max-w-[1120px] px-5 text-center">
        <div className="flex items-center justify-center gap-2.5">
          <MarkIcon className="h-11 w-11 text-[#6b4ee6] drop-shadow-[0_8px_18px_rgba(107,78,230,0.55)]" />
          <span className="type-headline text-[19px]">Spider Mail</span>
        </div>
        <h1 className="type-display mx-auto mt-7 max-w-[15ch] text-[clamp(2.7rem,6.6vw,4.75rem)] text-balance">
          Email that keeps <span className="text-ink-tertiary">to itself.</span>
        </h1>
        <p className="type-body mx-auto mt-6 max-w-[52ch] text-[18px] text-ink-secondary text-pretty sm:text-[19.5px]">
          A native Mac mail client that talks to your mail server and nothing else. Your mail is
          encrypted on disk, and the app shows you every connection it makes.
        </p>
        <div className="mt-9 flex flex-wrap items-center justify-center gap-3">
          <DownloadButton large />
          <a href="#privacy" className="btn btn-ghost px-6 py-3.5 text-[16.5px]">
            How it stays private
            <ArrowDownIcon className="h-4 w-4 text-ink-tertiary" />
          </a>
        </div>
        <p className="type-body mt-5 text-[12.5px] text-ink-tertiary">
          {release
            ? `Version ${release.version} · ${formatSize(release.size)} · macOS ${release.minimumSystem} or later · Free for 7 days, then a one-time purchase`
            : "Free for 7 days, then a one-time purchase. Requires macOS 15 or later."}
        </p>
        <div className="relative mx-auto mt-16 max-w-[1040px]">
          <div aria-hidden className="absolute inset-x-10 -top-6 -bottom-6 -z-10 rounded-[40px] bg-[#6b4ee6] opacity-30 blur-3xl" />
          <AppMock />
        </div>

        <dl className="mx-auto mt-20 grid max-w-[1040px] grid-cols-2 gap-px overflow-hidden rounded-[24px] border border-line bg-line text-left lg:grid-cols-4">
          {FACTS.map((f) => (
            <div key={f.label} className="bg-surface px-6 py-6">
              <dt className="sr-only">{f.label}</dt>
              <dd>
                <span className="type-display block font-mono text-[34px] tracking-tight text-ink">{f.n}</span>
                <span className="type-body mt-2 block text-[13.5px] text-ink-secondary">{f.label}</span>
              </dd>
            </div>
          ))}
        </dl>
      </div>
    </section>
  );
}
