import Link from "next/link";

import { DOWNLOADS_OPEN } from "@/lib/site";

import { DownloadIcon } from "./icons";

/* Every download link goes to /download, which redirects to the newest notarized release or says
   honestly that there is none yet. */
export default function DownloadButton({ large = false }: { large?: boolean }) {
  if (!DOWNLOADS_OPEN) {
    return (
      <Link href="/#download" className={`btn btn-primary ${large ? "px-6 py-3.5 text-[16.5px]" : "px-4 py-2 text-[14px]"}`}>
        Coming soon for Mac
      </Link>
    );
  }
  return (
    <a href="/download" className={`btn btn-primary ${large ? "px-6 py-3.5 text-[16.5px]" : "px-4 py-2 text-[14px]"}`}>
      <DownloadIcon className={large ? "h-5 w-5" : "h-4 w-4"} />
      Download for Mac
    </a>
  );
}
