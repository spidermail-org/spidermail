import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { connection } from "next/server";

import Footer from "@/components/Footer";
import Nav from "@/components/Nav";
import { downloadURL, latestRelease } from "@/lib/releases";

export const metadata: Metadata = {
  title: "Download",
  description: "Download Spider Mail for macOS 15 and later.",
  alternates: { canonical: "/download" },
};

/**
 * The one address every download link points at. At request time it redirects to the newest
 * notarized release in public/releases.json; with none published it says so rather than handing
 * out a link to nothing.
 */
export default async function DownloadPage() {
  await connection();
  const release = await latestRelease();
  if (release) redirect(downloadURL(release));

  return (
    <>
      <Nav />
      <main className="mx-auto flex min-h-[70vh] max-w-[560px] flex-col justify-center px-5 py-24">
        <h1 className="type-display text-[clamp(1.75rem,4vw,2.5rem)]">Not published yet.</h1>
        <p className="type-body mt-4 text-[17px] text-ink-secondary">
          The first release of Spider Mail is not available to download yet. It is being
          tested and will be here when it is ready.
        </p>
        <p className="type-body mt-6 text-[14px]">
          <Link href="/" className="text-accent hover:underline">Back to the site</Link>
        </p>
      </main>
      <Footer />
    </>
  );
}
