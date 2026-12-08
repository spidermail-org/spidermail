import type { Metadata } from "next";

import Footer from "@/components/Footer";
import LicenseKeyBox from "@/components/LicenseKeyBox";
import Nav from "@/components/Nav";

export const metadata: Metadata = {
  title: "Your licence key",
  description: "Get the Spider Mail licence key for a purchase.",
  alternates: { canonical: "/license" },
  robots: { index: false },
};

/** After checkout the buyer lands here with ?txn=...; anyone else can type the ID from a receipt. */
export default async function LicensePage({ searchParams }: { searchParams: Promise<{ txn?: string | string[] }> }) {
  const raw = (await searchParams).txn;
  const txn = (Array.isArray(raw) ? raw[0] : raw)?.trim() || "";
  return (
    <>
      <Nav />
      <main className="mx-auto min-h-[70vh] max-w-[640px] px-5 pt-36 pb-24">
        <h1 className="type-display text-[clamp(1.9rem,4.4vw,2.75rem)]">{txn ? "Thank you." : "Find your licence key"}</h1>
        <div className="mt-6">
          {txn ? (
            <LicenseKeyBox txn={txn} />
          ) : (
            <p className="type-body text-[16px] text-ink-secondary">
              Enter the transaction ID from your Paddle receipt. It starts with txn_.
            </p>
          )}
        </div>
        <form action="/license" method="get" className="mt-10 flex flex-wrap gap-2 border-t border-line pt-8">
          <label htmlFor="txn" className="sr-only">Transaction ID</label>
          <input
            id="txn" name="txn" required defaultValue="" placeholder="txn_…" autoComplete="off" spellCheck={false}
            className="min-w-0 flex-1 rounded-full border border-line bg-surface px-4 py-2.5 font-mono text-[13.5px] outline-none focus:border-accent"
          />
          <button type="submit" className="btn btn-ghost px-5 py-2.5 text-[14.5px]">Show key</button>
        </form>
      </main>
      <Footer />
    </>
  );
}
