"use client";

import { useEffect, useState } from "react";

type Answer = { status: "ready"; key: string } | { status: "pending" | "not-found" | "invalid" | "unavailable" | "error" };

/* Asks /api/license for the key of one purchase. Right after paying, Paddle may need a few seconds
   to mark the purchase paid, so "pending" is asked again for up to a minute. */
export default function LicenseKeyBox({ txn }: { txn: string }) {
  const [answer, setAnswer] = useState<Answer | null>(null);
  const [copied, setCopied] = useState(false);

  useEffect(() => {
    let stop = false;
    let tries = 0;
    async function ask() {
      let next: Answer;
      try {
        const response = await fetch(`/api/license?txn=${encodeURIComponent(txn)}`, { cache: "no-store" });
        next = (await response.json()) as Answer;
      } catch {
        next = { status: "error" };
      }
      if (stop) return;
      setAnswer(next);
      if (next.status === "pending" && ++tries < 20) setTimeout(ask, 3000);
    }
    ask();
    return () => { stop = true; };
  }, [txn]);

  if (!answer || answer.status === "pending") {
    return <p className="type-body text-[16px] text-ink-secondary">Confirming your payment with Paddle. This takes a few seconds…</p>;
  }
  if (answer.status === "ready") {
    return (
      <div>
        <p className="type-body text-[16px] text-ink-secondary">This is your licence key. Copy it and keep it somewhere safe.</p>
        <pre className="mt-4 overflow-x-auto rounded-[14px] border border-line bg-surface-2 px-4 py-4 font-mono text-[12.5px] break-all whitespace-pre-wrap select-all">
          <code>{answer.key}</code>
        </pre>
        <button
          type="button"
          className="btn btn-primary mt-4 px-5 py-2.5 text-[14.5px]"
          onClick={async () => { await navigator.clipboard.writeText(answer.key); setCopied(true); }}
        >
          {copied ? "Copied" : "Copy key"}
        </button>
        <ol className="type-body mt-8 list-decimal space-y-2 pl-5 text-[15px] text-ink-secondary">
          <li>Open Spider Mail and choose Spider Mail › Settings › Licence.</li>
          <li>Paste the key and press Use Key. It is checked on your Mac; the app contacts nobody.</li>
          <li>Keep your Paddle receipt. Its transaction ID brings this key back on this page at any time.</li>
        </ol>
      </div>
    );
  }
  const text = {
    "not-found": "No licence purchase was found for that transaction ID. Check it against your Paddle receipt; it starts with txn_.",
    invalid: "That does not look like a transaction ID. It starts with txn_ and is on your Paddle receipt.",
    unavailable: "Your purchase is confirmed, but keys cannot be made right now. Nothing is lost: try this page again later.",
    error: "This page could not reach the server. Check your connection and reload.",
  }[answer.status];
  return <p role="alert" className="type-body text-[16px] text-ink-secondary">{text}</p>;
}
