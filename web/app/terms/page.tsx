import type { Metadata } from "next";
import Link from "next/link";

import Footer from "@/components/Footer";
import { contactLine, List, Section } from "@/components/Legal";
import Nav from "@/components/Nav";
import { CONTACT_EMAIL, LEGAL_NAME, REFUND_DAYS, SOURCE_URL } from "@/lib/site";

export const metadata: Metadata = {
  title: "Terms",
  description: "The terms for using and buying Spider Mail: the trial, the licence key, payment, refunds and updates.",
  alternates: { canonical: "/terms" },
};

/*
  Sentences about what the app or the site does must be true of the code, like /privacy: the trial
  length is License.trialDays, a key has no end date and is checked without a connection
  (License.verify), a build from source has no licence check. UPDATED is the date of the last
  change to the text, not of the last deploy.
*/
const UPDATED = "8 December 2026";

export default function Terms() {
  return (
    <>
      <Nav />
      <main className="mx-auto max-w-[720px] px-5 pt-32 pb-24">
        <h1 className="type-display text-[clamp(2rem,4.5vw,2.75rem)]">Terms</h1>
        <p className="mt-3 text-[13px] text-ink-tertiary">Last updated {UPDATED}</p>

        <Section id="who" title="Who these terms are between">
          <p>
            These terms are between you and {LEGAL_NAME ? `${LEGAL_NAME}, who makes Spider Mail` : "the maker of Spider Mail"}{" "}
            (&quot;we&quot;). They cover the Spider Mail app for the Mac that you download from this website, and this
            website. By using the app or buying a licence you agree to them.
          </p>
        </Section>

        <Section id="trial" title="The trial">
          <p>
            You may use the whole app free for 7 days from the first time you open it. No payment, card or account is
            needed. When the trial ends the app asks for a licence key. Your mail is not deleted: what the app stored
            stays on your Mac and is shown again when you enter a key.
          </p>
        </Section>

        <Section id="licence" title="The licence">
          <List>
            <li>Buying gives you one licence key. It is a one-time purchase, not a subscription, and the key has no end date.</li>
            <li>The key is for you. You may use it on the Macs you use yourself. Do not publish it, share it or sell it.</li>
            <li>
              The key works with the version you bought and with later versions that accept the same kind of key. If a
              future major version is ever sold separately, your key keeps working with every version released before it.
            </li>
            <li>
              The key is checked on your Mac. The app does not contact us to check it, so we cannot switch a key off
              from a distance.
            </li>
            <li>
              The source code of Spider Mail is published under the GNU General Public License, version 3. That licence
              governs the source code and is not limited by these terms: you may build the app yourself, and a build
              from source does not ask for a key.
              {SOURCE_URL && (
                <>
                  {" "}<a href={SOURCE_URL} className="text-accent hover:underline">The source code is here.</a>
                </>
              )}
            </li>
          </List>
        </Section>

        <Section id="payment" title="Payment">
          <p>
            Our order process is conducted by our online reseller Paddle.com. Paddle.com is the Merchant of Record for
            all our orders. Paddle charges your
            payment method, adds any sales tax or VAT that applies where you live, and sends your receipt. Paddle&apos;s
            own terms for buyers apply to the payment.
          </p>
          <p>
            The price is the one shown on the <Link href="/pricing" className="text-accent hover:underline">pricing page</Link>{" "}
            when you buy. Prices there can change; a change does not affect a purchase already made.
          </p>
        </Section>

        <Section id="refunds" title="Refunds">
          <p>
            You can have a full refund within {REFUND_DAYS} days of buying, for any reason. The details are in the{" "}
            <Link href="/refund" className="text-accent hover:underline">refund policy</Link>.
          </p>
        </Section>

        <Section id="mail" title="Your mail and your accounts">
          <p>
            The app runs on your Mac and connects to your mail provider with the account you add. We have no access to
            your mail, your passwords or your Mac, and so cannot restore, recover or read anything for you. What the app
            stores and where it connects is described in the{" "}
            <Link href="/privacy" className="text-accent hover:underline">privacy policy</Link>. You are responsible
            for your mail accounts and for following your mail provider&apos;s rules.
          </p>
        </Section>

        <Section id="warranty" title="No warranty, and limits">
          <p>
            Spider Mail is provided as it is. We work to make it reliable, but we do not promise that it is free of
            faults or that it will work with every mail provider. As far as the law allows, we are not liable for lost
            mail, lost data, lost profit or other indirect loss, and our total liability to you is limited to the amount
            you paid for your licence.
          </p>
          <p>Nothing in these terms takes away rights the law gives you as a consumer where you live.</p>
        </Section>

        <Section id="changes" title="Changes and contact">
          <p>
            If these terms change, the date at the top changes with them. A change does not take away a licence you
            already bought.
          </p>
          {CONTACT_EMAIL && <p dangerouslySetInnerHTML={{ __html: contactLine(CONTACT_EMAIL) }} />}
        </Section>

        <p className="type-body mt-12 text-[14px]">
          <Link href="/refund" className="text-accent hover:underline">Refund policy</Link>
          {" · "}
          <Link href="/privacy" className="text-accent hover:underline">Privacy policy</Link>
          {" · "}
          <Link href="/" className="text-accent hover:underline">Back to the site</Link>
        </p>
      </main>
      <Footer />
    </>
  );
}
