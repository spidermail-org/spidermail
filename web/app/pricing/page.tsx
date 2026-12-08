import type { Metadata } from "next";
import { connection } from "next/server";

import BuyButton from "@/components/BuyButton";
import Footer from "@/components/Footer";
import Nav from "@/components/Nav";
import SectionHeader from "@/components/SectionHeader";
import { checkoutConfig, formatUSD, tierViews } from "@/lib/pricing";
import { latestRelease } from "@/lib/releases";
import { soldCount } from "@/lib/sales";
import { REFUND_DAYS } from "@/lib/site";

export const metadata: Metadata = {
  title: "Pricing",
  description: "Spider Mail is a one-time purchase after a 7-day free trial. No subscription.",
  alternates: { canonical: "/pricing" },
};

/* Every sentence here is the app's or the server's behaviour: the trial length is License.trialDays,
   the key check is License.verify (no connection), the tiers and counts are lib/pricing + lib/sales. */
const INCLUDED = [
  "Every feature. There is one edition.",
  "As many mail accounts as you like.",
  "A key that is checked on your Mac. The app never contacts us to verify it.",
];

const QUESTIONS = [
  { q: "Is there a subscription?", a: "No. You pay once and the key keeps working." },
  { q: "How does the trial work?", a: "Download the app and use all of it for 7 days. No card and no account. When the trial ends the app asks for a key; your mail stays on your Mac and comes back when you enter one." },
  { q: "Why does the price go up?", a: "The first buyers take a risk on a new app, so they pay less. Each price holds for a fixed number of licences; the counts on this page are the real numbers sold." },
  { q: "How do I get my key?", a: "It is shown on this site right after you pay. Your Paddle receipt has a transaction ID that brings the key back at any time on the licence page." },
  { q: "Who takes the payment?", a: "Paddle, as the merchant of record. Paddle charges your card, adds any sales tax or VAT, and sends the receipt. We receive no card details." },
  { q: "Can I get a refund?", a: `Yes. Ask within ${REFUND_DAYS} days of buying and you get all of it back, for any reason. The refund is made by Paddle to the payment method you used.` },
  { q: "The code is open. Why pay?", a: "The source is under GPL-3.0 and you may build it yourself; a build from source has no licence check. The price is for the signed, notarized app and the work behind it." },
];

export default async function PricingPage() {
  await connection();
  const views = tierViews(await soldCount());
  const current = views.find((v) => v.state === "current");
  const checkout = checkoutConfig();
  // Nobody should be able to pay for an app they cannot download: with live payments, Buy shows
  // only once a release is offered. Test mode is exempt so the checkout can be tried without one.
  const downloadable = Boolean(await latestRelease());
  const ready = current && checkout && (checkout.sandbox || downloadable);

  return (
    <>
      <Nav />
      <main className="pt-36 pb-10">
        <div className="mx-auto max-w-[1120px] px-5">
          <SectionHeader eyebrow="Pricing" title="Pay once." muted="Keep it.">
            Try everything free for 7 days. After that Spider Mail is a one-time purchase, with no subscription.
          </SectionHeader>

          {views.length === 0 ? (
            <div className="tile mx-auto mt-14 max-w-[560px] p-8 text-center">
              <h2 className="type-headline text-[20px]">Prices are not set yet.</h2>
              <p className="type-body mt-3 text-[15px] text-ink-secondary">Spider Mail is not on sale yet. This page will show the price when it is.</p>
            </div>
          ) : (
            <>
              <ol className="mt-14 grid grid-cols-1 gap-4 md:grid-cols-3">
                {views.map((v) => (
                  <li
                    key={v.priceId}
                    aria-current={v.state === "current" ? "step" : undefined}
                    className={`tile flex flex-col p-6 sm:p-7 ${v.state === "current" ? "ring-2 ring-accent" : ""} ${v.state === "sold-out" ? "opacity-55" : ""}`}
                  >
                    <p className="type-eyebrow text-ink-tertiary">
                      {v.seats === null ? "After that" : v.index === 0 ? `First ${v.seats} buyers` : `Next ${v.seats} buyers`}
                    </p>
                    <p className={`type-display mt-3 font-mono text-[44px] tracking-tight ${v.state === "sold-out" ? "line-through" : ""}`}>{formatUSD(v.usd)}</p>
                    <p className="type-body mt-1 text-[13.5px] text-ink-tertiary">one time, plus any sales tax or VAT</p>
                    <p className="type-body mt-5 text-[14.5px] font-medium">
                      {v.state === "sold-out" && "Sold out"}
                      {v.state === "current" && (v.left === null ? "The price now" : `${v.left} of ${v.seats} left at this price`)}
                      {v.state === "later" && (v.seats === null ? "The regular price" : "Opens when the price before it sells out")}
                    </p>
                    {v.seats !== null && (
                      <div aria-hidden className="mt-3 h-1.5 overflow-hidden rounded-full bg-surface-2">
                        <div className="h-full rounded-full bg-accent" style={{ width: `${Math.round((v.taken / v.seats) * 100)}%` }} />
                      </div>
                    )}
                  </li>
                ))}
              </ol>

              <div className="tile mx-auto mt-4 grid max-w-none gap-8 p-6 sm:p-8 md:grid-cols-[1.2fr_1fr] md:items-center">
                <div>
                  <h2 className="type-headline text-[20px]">What you get</h2>
                  <ul className="type-body mt-4 space-y-2.5 text-[15px] text-ink-secondary">
                    {INCLUDED.map((x) => (
                      <li key={x} className="flex gap-2.5"><span aria-hidden className="mt-[9px] h-1.5 w-1.5 shrink-0 rounded-full bg-accent" />{x}</li>
                    ))}
                  </ul>
                </div>
                <div>
                  {ready ? (
                    <>
                      <BuyButton token={checkout.token} sandbox={checkout.sandbox} priceId={current.priceId} label={`Buy Spider Mail for ${formatUSD(current.usd)}`} />
                      <p className="type-body mt-3 text-[12.5px] text-ink-tertiary">
                        Payment is handled by Paddle. Pressing the button loads Paddle&apos;s checkout from cdn.paddle.com; until then this page loads nothing from Paddle.
                        {checkout.sandbox && " Test mode: no real payment is taken."}
                      </p>
                      <p className="type-body mt-2 text-[12.5px] text-ink-tertiary">
                        Full refund within {REFUND_DAYS} days.{" "}
                        <a href="/refund" className="underline hover:text-ink">Refund policy</a>
                        {" · "}
                        <a href="/terms" className="underline hover:text-ink">Terms</a>
                      </p>
                    </>
                  ) : (
                    <p className="type-body text-[15px] text-ink-secondary">
                      {current && checkout && !downloadable
                        ? "Buying opens when the app can be downloaded. It is still being tested."
                        : "Buying is not open yet. The trial needs no payment."}
                    </p>
                  )}
                </div>
              </div>
            </>
          )}

          <div className="mx-auto mt-24 max-w-[820px]">
            <SectionHeader eyebrow="Questions" title="Paying for Spider Mail," muted="plainly." />
            <div className="tile mt-12 divide-y px-6 sm:px-8">
              {QUESTIONS.map((x) => (
                <details key={x.q} className="group py-5">
                  <summary className="type-headline flex cursor-pointer list-none items-center justify-between gap-6 text-[16.5px] [&::-webkit-details-marker]:hidden">
                    {x.q}
                    <span aria-hidden className="text-[20px] text-ink-tertiary transition-transform group-open:rotate-45">+</span>
                  </summary>
                  <p className="type-body mt-3 max-w-[64ch] text-[15px] text-ink-secondary">{x.a}</p>
                </details>
              ))}
            </div>
            <p className="type-body mt-6 text-center text-[13.5px] text-ink-tertiary">
              <a href="/refund" className="underline hover:text-ink">Refund policy</a>
              {" · "}
              <a href="/terms" className="underline hover:text-ink">Terms</a>
              {" · "}
              <a href="/privacy" className="underline hover:text-ink">Privacy policy</a>
            </p>
          </div>
        </div>
      </main>
      <Footer />
    </>
  );
}
