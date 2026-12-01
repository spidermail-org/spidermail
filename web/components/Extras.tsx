import { AgentIcon, SparkIcon, TerminalIcon } from "./icons";
import SectionHeader from "./SectionHeader";

/*
 * The parts most people will not need. Each sentence is the app's behaviour: MailCLI and the
 * terminal client (SpiderMCP, SpiderTUI), SpiderAI (off by default, only on a click, every call in
 * the ledger), MailTools (no send, no permanent delete, sign-in mail hidden, every call logged).
 */

/* `spider list` rows in the command's own column layout (MailCLI.render); the mail is made up. */
const ROWS = [
  "1042   ●   2026-12-01 09:41  Elin Lindqvist           Invoice from Northwind",
  "1041   ● + 2026-12-01 09:12  Tomas Oliveira           Re: Saturday ride",
  "1038    ⚑  2026-11-30 17:05  Maya Chen                Lease renewal",
  "1035       2026-11-29 11:30  Ravi Menon               Photos from the trip",
];

function TerminalDrawing() {
  return (
    <div role="img" aria-label="A terminal running the command spider list, which prints four messages with their number, date, sender and subject." className="overflow-hidden rounded-[14px] border border-white/10 bg-[#0d0c12] text-left shadow-[0_20px_50px_-20px_rgba(0,0,0,0.6)]">
      <div className="flex gap-1.5 border-b border-white/10 px-3.5 py-2.5">
        <span className="h-2.5 w-2.5 rounded-full bg-[#ff5f57]" />
        <span className="h-2.5 w-2.5 rounded-full bg-[#febc2e]" />
        <span className="h-2.5 w-2.5 rounded-full bg-[#28c840]" />
      </div>
      <pre className="overflow-x-auto px-4 py-4 font-mono text-[11px] leading-[1.75] text-white/70">
        <code>
          <span className="text-[#9c82f0]">$</span> <span className="text-white">spider list</span>{"\n"}
          {ROWS.join("\n")}{"\n"}
          <span className="text-[#9c82f0]">$</span> <span className="inline-block h-[14px] w-[7px] translate-y-[2px] bg-white/70" />
        </code>
      </pre>
    </div>
  );
}

export default function Extras() {
  return (
    <section id="more" className="py-28">
      <div className="mx-auto max-w-[1120px] px-5">
        <SectionHeader eyebrow="If you want them" title="A terminal, AI and agents." muted="On your terms.">
          Three things most mail apps either leave out or switch on for you. Here AI and agents stay off until
          you turn them on, and what they do is on the record.
        </SectionHeader>
        <ul className="mt-16 grid grid-cols-1 gap-4 lg:grid-cols-2">
          <li className="tile grid items-center gap-8 p-6 sm:p-8 lg:col-span-2 lg:grid-cols-[1fr_1.7fr]">
            <div>
              <TerminalIcon className="h-7 w-7 text-accent" />
              <h3 className="type-headline mt-4 text-[22px]">Your mail, in a terminal</h3>
              <p className="type-body mt-3 text-[15px] text-ink-secondary">
                A full-screen terminal client and a <code className="font-mono text-[13.5px] text-ink">spider</code> command,
                both inside the same app. List, search, read, archive, flag and draft from a prompt, with{" "}
                <code className="font-mono text-[13.5px] text-ink">--json</code> for scripts. The command never sends
                mail and never opens a connection: changes are queued and the app carries them out.
              </p>
            </div>
            <div className="inset min-w-0 p-3 sm:p-5"><TerminalDrawing /></div>
          </li>
          <li className="tile p-6 sm:p-7">
            <SparkIcon className="h-7 w-7 text-accent" />
            <h3 className="type-headline mt-4 text-[18px]">AI, off until you turn it on</h3>
            <p className="type-body mt-2 text-[14.5px] text-ink-secondary">
              Summarise a conversation, translate, suggest a reply, rewrite a draft, or ask a question about
              your mail. It runs only when you click, never in the background. You choose where: Apple&apos;s
              on-device model (macOS 26 or later), a model server on your own Mac, or a provider you pick with
              your own key. Every call to a provider is listed in the network ledger.
            </p>
          </li>
          <li className="tile p-6 sm:p-7">
            <AgentIcon className="h-7 w-7 text-accent" />
            <h3 className="type-headline mt-4 text-[18px]">Agents that cannot send</h3>
            <p className="type-body mt-2 text-[14.5px] text-ink-secondary">
              A built-in MCP server lets AI agents on your Mac read and organise mail, once you allow it in
              Settings. They can search, archive, flag and write drafts. They cannot send or permanently
              delete, they are not shown sign-in codes or password resets, and every call they make is listed
              in Agent Activity.
            </p>
          </li>
        </ul>
      </div>
    </section>
  );
}
