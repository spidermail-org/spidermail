import type { Release } from "@/lib/releases";
import { formatDate, formatSize } from "@/lib/releases";

import DownloadButton from "./DownloadButton";

const SPECS = [
  { label: "Requires", value: "macOS 15 or later" },
  { label: "Runs on", value: "Apple silicon and Intel" },
  { label: "Price", value: "Free" },
  { label: "Licence", value: "GPL-3.0" },
  { label: "Accounts", value: "Gmail, and any IMAP and SMTP account" },
  { label: "Signing in", value: "An app password from your provider" },
  { label: "Your mail", value: "On this Mac, encrypted" },
  { label: "Updates", value: "The app checks only when you choose Check for Updates, never by itself. New versions are downloaded here" },
];

function DownloadCard({ release }: { release: Release | null }) {
  if (!release) {
    return (
      <div className="pane rounded-[24px] px-8 py-12 text-center">
        <h2 className="type-display text-[clamp(1.6rem,3.5vw,2.25rem)]">Not published yet.</h2>
        <p className="type-body mx-auto mt-3 max-w-[46ch] text-[16px] text-ink-secondary">
          The first release is being tested. It will appear here once Apple has notarized it, so that
          your Mac can confirm it is the build we made.
        </p>
      </div>
    );
  }
  return (
    <div className="pane rounded-[24px] px-6 py-12 text-center sm:px-10">
      <h2 className="type-display text-[clamp(1.6rem,3.5vw,2.25rem)]">Get Spider Mail {release.version}</h2>
      <p className="type-body mt-3 text-[15px] text-ink-secondary">
        Released {formatDate(release.date)} · {formatSize(release.size)} · notarized by Apple
      </p>
      <div className="mt-7"><DownloadButton large /></div>
      <div className="mx-auto mt-8 max-w-[640px] text-left">
        <p className="text-[13px] text-ink-tertiary">To check the download is the file we published, compare its SHA-256 in Terminal:</p>
        <pre className="mt-2 overflow-x-auto rounded-[12px] bg-field px-4 py-3 font-mono text-[12px]">
          <code>{`shasum -a 256 ~/Downloads/${release.file}`}</code>
        </pre>
        <p className="mt-3 text-[13px] text-ink-tertiary">It should print:</p>
        <pre className="mt-2 overflow-x-auto rounded-[12px] bg-field px-4 py-3 font-mono text-[12px]">
          <code>{release.sha256}</code>
        </pre>
      </div>
    </div>
  );
}

export default function Specs({ release }: { release: Release | null }) {
  return (
    <section id="specs" className="py-24">
      <div className="mx-auto max-w-[1080px] px-5">
        <h2 className="type-display text-[clamp(2rem,4.5vw,3rem)]">The details.</h2>
        <dl className="mt-10 grid gap-x-12 sm:grid-cols-2">
          {SPECS.map((s) => (
            <div key={s.label} className="flex items-baseline justify-between gap-6 border-t py-4">
              <dt className="shrink-0 text-[14px] text-ink-tertiary">{s.label}</dt>
              <dd className="type-body text-right text-[15px] font-medium">{s.value}</dd>
            </div>
          ))}
        </dl>
        <div id="download" className="wash mt-16 rounded-[28px] p-3 sm:p-5">
          <DownloadCard release={release} />
        </div>
      </div>
    </section>
  );
}
