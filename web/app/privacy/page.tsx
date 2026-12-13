import type { Metadata } from "next";
import Link from "next/link";

import Footer from "@/components/Footer";
import { contactLine, List, Section } from "@/components/Legal";
import Nav from "@/components/Nav";
import { CONTACT_EMAIL, SOURCE_URL } from "@/lib/site";

export const metadata: Metadata = {
  title: "Privacy policy",
  description: "What Spider Mail stores, what it sends and to whom, and what its makers receive: nothing.",
  alternates: { canonical: "/privacy" },
};

/*
  Every sentence here describes what the app's code does (see the repository's CLAUDE.md for where).
  Change the app's behaviour and this page changes with it, like components/Privacy.tsx.
  UPDATED is the date of the last change to the text, not of the last deploy.
*/
const UPDATED = "11 December 2026";

export default function PrivacyPolicy() {
  return (
    <>
      <Nav />
      <main className="mx-auto max-w-[720px] px-5 pt-32 pb-24">
        <h1 className="type-display text-[clamp(2rem,4.5vw,2.75rem)]">Privacy policy</h1>
        <p className="mt-3 text-[13px] text-ink-tertiary">Last updated {UPDATED}</p>

        <Section id="short" title="The short version">
          <p>
            Spider Mail is an email app that runs on your Mac. Your mail, your passwords and your sign-in
            tokens stay on your Mac. The people who make Spider Mail run no server that your mail passes
            through, have no account system, and receive nothing from the app: no analytics, no crash
            reports, no usage data.
          </p>
          <p>
            The app talks to your mail provider and, if you signed in with Google or Microsoft, to their
            sign-in server to keep that sign-in valid. Everything else it can connect to follows from a
            choice you made, and the app keeps a list of where it connected, with the reason, in its
            Network Activity window.
          </p>
        </Section>

        <Section id="stored" title="What is stored, and where">
          <List>
            <li>
              <strong className="text-ink">Mail.</strong> Messages you have synced are kept in one database file in the app&apos;s
              own folder on your Mac. The whole file is encrypted (SQLCipher) with a key that is kept in your macOS Keychain.
            </li>
            <li>
              <strong className="text-ink">Passwords and sign-in tokens.</strong> App passwords and the tokens from Sign in with
              Google or Microsoft are kept in your macOS Keychain, never in a file. So are API keys for an AI provider, if
              you add one.
            </li>
            <li>
              <strong className="text-ink">Settings.</strong> Account addresses, server names and your preferences are kept in
              the app&apos;s folder and its preferences on your Mac.
            </li>
            <li>
              <strong className="text-ink">Attachments you open.</strong> A copy is written to the app&apos;s temporary folder
              when you preview or open one. A preview&apos;s copy is removed when the preview closes. A copy opened in another
              app stays until Spider Mail quits or next starts, when the folder is emptied.
            </li>
            <li>
              <strong className="text-ink">Notifications.</strong> A new-mail notification shows the sender, the subject and
              which account it arrived in, not the text of the message. macOS keeps delivered notifications outside the
              app&apos;s encrypted database.
            </li>
            <li>
              <strong className="text-ink">People and choices.</strong> The app remembers the addresses you have written to (to
              suggest them when you type), your choices per sender (which tab their mail belongs in, whether to load their
              images), your templates and signatures. These are in the same encrypted database.
            </li>
          </List>
          <p>None of this is copied to us or to any server of ours. We do not have one for the app.</p>
        </Section>

        <Section id="connections" title="What the app connects to">
          <p>Without a further click from you, the app connects to:</p>
          <List>
            <li>
              <strong className="text-ink">Your mail provider</strong> (IMAP and SMTP), to read, send and organise your mail, with the
              account you added.
            </li>
            <li>
              <strong className="text-ink">Google&apos;s or Microsoft&apos;s sign-in server,</strong> if you chose Sign in with
              Google or Microsoft. Your browser opens their sign-in page, and the app never sees your password. It receives a
              token, and afterwards renews that token with Google or Microsoft by itself whenever it expires.
            </li>
            <li>
              <strong className="text-ink">Image servers, if you switched that on.</strong> If you told the app to always load
              images from a sender, opening a message from that sender loads its images, provided your mail provider has
              authenticated the message. A setting that is off unless you turn it on does the same for every message
              your mail provider has authenticated.
            </li>
            <li>
              <strong className="text-ink">Sender logos, if you switched that on.</strong> A setting that is off unless you
              turn it on shows a company&apos;s verified logo beside its mail. For a message your mail provider has
              authenticated, the app asks once per sender domain, through your Mac&apos;s DNS, whether the domain publishes
              a mark certificate, and if so downloads that certificate from the address the domain names. The request
              carries no cookie and nothing about you or the message; the server sees your IP address and can tell that
              someone receives mail from that sender. The logo is taken from the certificate, kept on your Mac, and
              removed when you turn the setting off.
            </li>
          </List>
          <p>Only when you ask each time, it also connects to:</p>
          <List>
            <li>
              <strong className="text-ink">Servers that host a message&apos;s images.</strong> Messages open with remote content
              blocked, and images load after you choose Load Images. Images the app recognises as tracking images are removed
              either way. An image server can pass the request on to another server, as on any web page.
            </li>
            <li>
              <strong className="text-ink">A mailing list&apos;s unsubscribe address,</strong> when you click Unsubscribe.
            </li>
            <li>
              <strong className="text-ink">An AI provider you set up yourself.</strong> AI features are off until you turn them
              on and choose a provider: the model built into your Mac, a model server on your own Mac, or a cloud provider with
              your own API key. Text is sent only when you click an AI action and never in the background. What is sent is
              the conversation you are viewing, the draft text you asked it to rewrite or, for the chat (Ask AI), your question
              and up to sixteen messages the app finds on your Mac for it. On a follow-up, the sender and subject lines of the messages the chat
              already listed are sent too. If you ask the chat to archive, trash, flag or mark messages, nothing is changed
              until you press the button it shows. With a cloud provider, that text is handled under that
              provider&apos;s terms, not ours.
            </li>
            <li>
              <strong className="text-ink">This website,</strong> when you choose Check for Updates. The app requests one file,
              the list of published versions. The request carries no identifier and nothing about your mail; the site sees your
              IP address, as for any page view. The app never checks by itself and never downloads or installs an update.
            </li>
          </List>
          <p>
            Links you click in a message open in your web browser, which then connects to the site. In formatted (HTML)
            messages the app removes common tracking parameters from links first. Answering a calendar invitation sends an
            email to its organiser, through your mail provider, after the usual Undo Send time.
          </p>
          <p>
            These connections are recorded on your Mac in the app&apos;s Network Activity window, with the server and the
            reason, and kept for 30 days. The list names the servers the app itself contacts or that a message names; it cannot
            see where an image server forwards a request.
          </p>
        </Section>

        <Section id="agents" title="AI agents on your Mac">
          <p>
            Spider Mail can let AI agents that run on your Mac (for example a coding assistant) read and organise your mail
            through a built-in connection. This is off until you turn it on in Settings. Through it, agents can never send
            mail or delete it permanently, mail the app recognises as sign-in codes or password resets is hidden from them, and
            every action they take is listed in the app for 30 days. What an agent reads is passed on by that agent to its own
            AI provider, under that provider&apos;s terms.
          </p>
          <p>
            Separately, the <code className="rounded bg-field px-1 py-0.5 font-mono text-[13px]">spider</code> command lets
            you read and organise mail from your own terminal. It acts as you: it shows all mail and is not listed as agent
            activity. Outside a terminal (in scripts, or run by an agent) it works only if you allow that in Settings.
          </p>
        </Section>

        <Section id="google" title="Google user data">
          <p>
            If you sign in with Google, Spider Mail asks for access to your Gmail (the scope{" "}
            <code className="rounded bg-field px-1 py-0.5 font-mono text-[13px]">https://mail.google.com/</code>), which is
            what Google requires for mail apps that use IMAP and SMTP.
          </p>
          <List>
            <li>
              <strong className="text-ink">What is accessed:</strong> your messages, folders and labels, and the ability to send
              mail and to move, flag and delete messages as you direct.
            </li>
            <li>
              <strong className="text-ink">How it is used:</strong> only to show you your mail and carry out what you do in the
              app, on your Mac.
            </li>
            <li>
              <strong className="text-ink">Where it is kept:</strong> on your Mac, encrypted, as described above. The Google
              sign-in token is kept in your macOS Keychain.
            </li>
            <li>
              <strong className="text-ink">Who it is shared with:</strong> nobody, by us: we never receive it. It leaves your Mac
              only through features you turned on or actions you took, all listed above: text you send to an AI provider you
              chose, or mail read by an agent you allowed.
            </li>
            <li>
              <strong className="text-ink">What it is never used for:</strong> advertising, building profiles, selling, or
              training AI models. No person at Spider Mail can read it, because it never reaches us.
            </li>
          </List>
          <p>
            Spider Mail&apos;s use and transfer of information received from Google APIs adheres to the{" "}
            <a href="https://developers.google.com/terms/api-services-user-data-policy" className="text-accent hover:underline" rel="noreferrer">
              Google API Services User Data Policy
            </a>
            , including the Limited Use requirements.
          </p>
          <p>
            You can withdraw the app&apos;s access at any time in your Google Account, under Security, then third-party
            access.
          </p>
        </Section>

        <Section id="delete" title="Removing your data">
          <List>
            <li>
              Removing an account in the app deletes its mail, drafts and queued changes from your Mac, along with its saved
              password or sign-in token. Nothing on your mail server is changed.
            </li>
            <li>
              What is shared between your accounts stays until you delete the app&apos;s data: the addresses you have written
              to, your per-sender choices, your templates, and any AI key you added.
            </li>
            <li>
              Deleting the app, its folder in your Library and its Keychain items (they start with
              &quot;com.nihaln.spidermail&quot;) removes everything it stored.
            </li>
            <li>
              There is nothing from the app to ask us to delete, because we receive nothing from it. If you bought a licence,
              see the next section.
            </li>
          </List>
        </Section>

        <Section id="licence" title="Buying a licence">
          <p>
            After a 7-day trial the app asks for a licence key. Neither the trial nor the key involves a connection: the
            date the trial started and your key are kept in your macOS Keychain, and a key is checked on your Mac by its
            signature. The app never tells us that it is installed, running, on trial or licensed.
          </p>
          <List>
            <li>
              <strong className="text-ink">Who takes the payment:</strong> Paddle, as the merchant of record. Your name, email
              address, payment details and country go to Paddle under Paddle&apos;s privacy policy. We never receive your card
              details.
            </li>
            <li>
              <strong className="text-ink">What this website keeps:</strong> the transaction IDs of completed purchases, to count
              how many licences have been sold. No name, address or email is stored with them.
            </li>
            <li>
              <strong className="text-ink">What is in a key:</strong> the transaction ID of your purchase and the day the key was
              made. Nothing else, and nothing about your Mac.
            </li>
            <li>
              <strong className="text-ink">Getting your key again:</strong> the licence page asks Paddle whether the transaction
              ID you enter is a paid purchase and, if so, makes the key again. Keys are not stored on this website.
            </li>
          </List>
        </Section>

        <Section id="site" title="This website">
          <p>
            The analytics described here are on this website only. The app has no analytics: it never loads this script,
            and it contacts this website only when you choose Check for Updates.
          </p>
          <p>
            This site itself sets no cookies. It counts visits with Webyz, an analytics service: one script is loaded from
            api.webyz.io, and it sends the page address, the page title, the page you came from, your browser&apos;s
            language and your screen size, how long the page was visible and how far you scrolled, and it records clicks on
            links to other sites and on file downloads. Webyz
            receives your IP address with each request, as any server does. The script stores nothing in your browser
            and sends nothing when your browser has Do Not Track turned on.
          </p>
          <p>
            One more thing can load, and only if you ask for it: pressing Buy on the pricing page loads Paddle&apos;s
            checkout from cdn.paddle.com. From then on Paddle runs the payment form and may set its own cookies, under
            Paddle&apos;s privacy policy. Until you press that button nothing is loaded from Paddle. Nothing else is loaded
            from another server.
          </p>
          <p>
            The site is served through Cloudflare, a
            network provider that sits in front of our server, so Cloudflare handles each request too. Like any web server, ours
            keeps ordinary access logs (IP address, time and the file requested), which are used only to keep the
            site running. Downloading the app or checking for updates appears in those logs like any other request.
          </p>
        </Section>

        <Section id="changes" title="Changes and contact">
          <p>
            If the app starts doing something this page does not describe, the page is wrong and will be corrected: the date at
            the top changes with every edit.
            {SOURCE_URL && (
              <>
                {" "}The app is open source, so every statement here can be checked against{" "}
                <a href={SOURCE_URL} className="text-accent hover:underline">the code</a>.
              </>
            )}
          </p>
          {CONTACT_EMAIL && (
            <p dangerouslySetInnerHTML={{ __html: contactLine(CONTACT_EMAIL) }} />
          )}
        </Section>

        <p className="type-body mt-12 text-[14px]">
          <Link href="/" className="text-accent hover:underline">Back to the site</Link>
        </p>
      </main>
      <Footer />
    </>
  );
}
