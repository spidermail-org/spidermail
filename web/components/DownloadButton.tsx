import { DownloadIcon } from "./icons";

/* Every download link goes to /download, which redirects to the newest notarized release or says
   honestly that there is none yet. */
export default function DownloadButton({ large = false }: { large?: boolean }) {
  return (
    <a
      href="/download"
      className={`inline-flex items-center gap-2 rounded-full bg-accent font-medium text-white transition-colors hover:bg-accent-hover ${
        large ? "px-6 py-3 text-[17px]" : "px-4 py-2 text-[14px]"
      }`}
    >
      <DownloadIcon className={large ? "h-5 w-5" : "h-4 w-4"} />
      Download for Mac
    </a>
  );
}
