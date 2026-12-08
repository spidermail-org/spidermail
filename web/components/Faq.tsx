import { DOWNLOADS_OPEN } from "@/lib/site";

import { PlusIcon } from "./icons";
import SectionHeader from "./SectionHeader";

/* Answers are the app's behaviour, like everything else on this page. Plain <details>: no script. */
const QUESTIONS = [
  { q: "What does it cost?", a: "The app is free to use for 7 days. After that it is a one-time purchase, with no subscription and no account to create; the pricing page has the current price. The code is licensed under GPL-3.0, and a build you make from it yourself needs no licence key." },
  { q: "Does the app contact you to check my licence?", a: "No. A licence key is a signed text. The app checks the signature on your Mac and makes no connection to do it." },
  { q: "Which mail accounts work?", a: "Gmail, and any account that offers IMAP and SMTP. You sign in with an app password from your provider." },
  { q: "Where is my mail kept?", a: "On your Mac, in one encrypted database whose key is in your Keychain, and on your mail server as with any IMAP app. We run no server that your mail passes through." },
  { q: "How do I see what the app connects to?", a: "Open Window > Network Activity. Each connection is listed with its time, its reason and the server, and the list is kept on your Mac for 30 days." },
  { q: "Does the app update itself?", a: "No. It checks only when you choose Check for Updates, and it never downloads or installs anything: it tells you a new version exists and opens this site's download page." },
  { q: "Does AI read my mail?", a: "Not unless you turn AI on and then click an AI action. That request sends the text of the mail it needs to the provider you chose, or to nobody when you use a model on your Mac. Nothing runs in the background." },
  { q: "What happens when I remove an account?", a: "Its mail is deleted from this Mac, along with its Keychain items. Nothing on your mail server is touched." },
  { q: "How do I check the download is genuine?", a: "Every build listed here is notarized by Apple, so your Mac checks it when you open it. You can also compare the file's SHA-256 with the one printed in the download section below." },
];

export default function Faq() {
  const questions = DOWNLOADS_OPEN ? QUESTIONS : QUESTIONS.filter((x) => !x.q.includes("download"));
  return (
    <section id="faq" className="py-28">
      <div className="mx-auto max-w-[820px] px-5">
        <SectionHeader eyebrow="Good to know" title="Questions," muted="answered plainly." />
        <div className="tile mt-14 divide-y px-6 sm:px-8">
          {questions.map((x) => (
            <details key={x.q} className="group py-5">
              <summary className="type-headline flex cursor-pointer list-none items-center justify-between gap-6 text-[16.5px] [&::-webkit-details-marker]:hidden">
                {x.q}
                <PlusIcon className="h-5 w-5 shrink-0 text-ink-tertiary transition-transform group-open:rotate-45" />
              </summary>
              <p className="type-body mt-3 max-w-[64ch] text-[15px] text-ink-secondary">{x.a}</p>
            </details>
          ))}
        </div>
      </div>
    </section>
  );
}
