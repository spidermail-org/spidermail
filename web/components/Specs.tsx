import type { Release } from "@/lib/releases";
import { formatDate, formatSize } from "@/lib/releases";

import DownloadButton from "./DownloadButton";
import { MarkIcon } from "./icons";
import SectionHeader from "./SectionHeader";

const SPECS = [
  { label: "Requires", value: "macOS 15 or later" },
  { label: "Runs on", value: "Apple silicon and Intel" },
  { label: "Price", value: "7-day free trial, then a one-time purchase" },
  { label: "Source code", value: "GPL-3.0" },
  { label: "Accounts", value: "Gmail, and any IMAP and SMTP account" },
  { label: "Signing in", value: "An app password from your provider" },
  { label: "Your mail", value: "On this Mac, encrypted" },
  { label: "Updates", value: "The app checks only when you choose Check for Updates, never by itself. New versions are downloaded here" },
];

function DownloadCard({ release }: { release: Release | null }) {
  return (
    <div className="stage relative isolate overflow-hidden rounded-[32px] border border-line px-6 py-16 text-center sm:px-10 sm:py-20">
      <MarkIcon className="mx-auto h-[72px] w-[72px] text-[#6b4ee6] drop-shadow-[0_14px_30px_rgba(107,78,230,0.6)]" />
      {release ? (
        <>
          <h2 className="type-display mt-7 text-[clamp(2rem,4.6vw,3.25rem)]">Get Spider Mail {release.version}</h2>
          <p className="type-body mt-4 text-[15px] text-ink-secondary">
            Released {formatDate(release.date)} · {formatSize(release.size)} · notarized by Apple
          </p>
          <div className="mt-8"><DownloadButton large /></div>
          <div className="mx-auto mt-12 max-w-[660px] rounded-[20px] border border-line bg-surface p-5 text-left sm:p-6">
            <p className="text-[13px] text-ink-secondary">To check the download is the file we published, compare its SHA-256 in Terminal:</p>
            <pre className="mt-2 overflow-x-auto rounded-[12px] bg-surface-2 px-4 py-3 font-mono text-[12px]">
              <code>{`shasum -a 256 ~/Downloads/${release.file}`}</code>
            </pre>
            <p className="mt-4 text-[13px] text-ink-secondary">It should print:</p>
            <pre className="mt-2 overflow-x-auto rounded-[12px] bg-surface-2 px-4 py-3 font-mono text-[12px]">
              <code>{release.sha256}</code>
            </pre>
          </div>
        </>
      ) : (
        <>
          <h2 className="type-display mt-7 text-[clamp(2rem,4.6vw,3.25rem)]">Not published yet.</h2>
          <p className="type-body mx-auto mt-4 max-w-[46ch] text-[16px] text-ink-secondary">
            The first release is being tested. It will appear here when it is ready, notarized by Apple so
            that your Mac can confirm it is the build we made.
          </p>
        </>
      )}
    </div>
  );
}

export default function Specs({ release }: { release: Release | null }) {
  return (
    <section id="specs" className="py-28">
      <div className="mx-auto max-w-[1120px] px-5">
        <SectionHeader eyebrow="Requirements" title="The details." />
        <dl className="tile mt-14 grid gap-x-12 px-6 py-2 sm:grid-cols-2 sm:px-8">
          {SPECS.map((s, i) => (
            <div key={s.label} className={`flex items-baseline justify-between gap-6 py-4 ${i === 0 ? "" : "border-t"} ${i === 1 ? "sm:border-t-0" : ""}`}>
              <dt className="shrink-0 text-[14px] text-ink-tertiary">{s.label}</dt>
              <dd className="type-body text-right text-[15px] font-medium">{s.value}</dd>
            </div>
          ))}
        </dl>
        <div id="download" className="mt-16">
          <DownloadCard release={release} />
        </div>
      </div>
    </section>
  );
}
