import type { Metadata } from "next";
import Link from "next/link";

import Footer from "@/components/Footer";
import { contactLine, List, Section } from "@/components/Legal";
import Nav from "@/components/Nav";
import { CONTACT_EMAIL, REFUND_DAYS } from "@/lib/site";

export const metadata: Metadata = {
  title: "Refund policy",
  description: `A full refund within ${REFUND_DAYS} days of buying Spider Mail, for any reason.`,
  alternates: { canonical: "/refund" },
};

/* UPDATED is the date of the last change to the text, not of the last deploy. */
const UPDATED = "8 December 2026";

export default function RefundPolicy() {
  return (
    <>
      <Nav />
      <main className="mx-auto max-w-[720px] px-5 pt-32 pb-24">
        <h1 className="type-display text-[clamp(2rem,4.5vw,2.75rem)]">Refund policy</h1>
        <p className="mt-3 text-[13px] text-ink-tertiary">Last updated {UPDATED}</p>

        <Section id="short" title="The short version">
          <p>
            If you bought Spider Mail and it is not for you, ask within {REFUND_DAYS} days of the purchase and you
            get all of your money back. You do not have to give a reason.
          </p>
          <p>
            The app is free to use in full for 7 days before it asks for a key, so you can find out whether it suits
            you before paying anything.
          </p>
        </Section>

        <Section id="how" title="How to ask">
          <List>
            <li>
              Write to us from the email address you bought with, or include the transaction ID from your Paddle
              receipt (it starts with <code className="rounded bg-field px-1 py-0.5 font-mono text-[13px]">txn_</code>).
            </li>
            <li>
              The refund is made by Paddle, who took the payment, to the payment method you used. The amount is what
              you paid, including any sales tax or VAT.
            </li>
            <li>How long the money takes to arrive depends on your bank or card.</li>
          </List>
          {CONTACT_EMAIL && <p dangerouslySetInnerHTML={{ __html: contactLine(CONTACT_EMAIL, "Refund requests:") }} />}
        </Section>

        <Section id="after" title="After a refund">
          <p>
            A refund ends your licence. Please stop using the key and do not pass it on. Your mail is not affected:
            it stays on your mail server and on your Mac.
          </p>
        </Section>

        <Section id="later" title={`After ${REFUND_DAYS} days`}>
          <p>
            After {REFUND_DAYS} days a refund is no longer automatic. If something is wrong with the app, write to
            us anyway. Any right to withdraw or to a refund that the law gives you where you live applies in every
            case and is not limited by this page.
          </p>
        </Section>

        <p className="type-body mt-12 text-[14px]">
          <Link href="/terms" className="text-accent hover:underline">Terms</Link>
          {" · "}
          <Link href="/pricing" className="text-accent hover:underline">Pricing</Link>
          {" · "}
          <Link href="/" className="text-accent hover:underline">Back to the site</Link>
        </p>
      </main>
      <Footer />
    </>
  );
}
