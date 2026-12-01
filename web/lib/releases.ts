import { readFile } from "node:fs/promises";
import path from "node:path";

import { DOWNLOADS_OPEN, RELEASES_PATH } from "./site";

/**
 * Published releases, newest first, from `public/releases.json`.
 *
 * Nobody edits that file by hand: `dev/release.sh` adds an entry only after Apple has notarized
 * the disk image, so every entry here is something Gatekeeper will open. The file is deployed
 * with the site, so the download link moves with the release and there is nothing to remember.
 *
 * Entries are checked before use. The file is ours, but a redirect target and a checksum shown to
 * people are not the place to trust a string because of where it was read from.
 */
export type Release = {
  version: string;
  build: string;
  file: string;
  size: number;
  sha256: string;
  date: string;
  minimumSystem: string;
};

const FILE = /^SpiderMail-\d+(\.\d+){1,3}\.dmg$/;
const SHA256 = /^[0-9a-f]{64}$/;
const DATE = /^\d{4}-\d{2}-\d{2}$/;

export function validReleases(json: unknown): Release[] {
  const list = (json as { releases?: unknown })?.releases;
  if (!Array.isArray(list)) return [];
  return list.filter(
    (r): r is Release =>
      typeof r?.version === "string" &&
      typeof r?.build === "string" &&
      typeof r?.file === "string" && FILE.test(r.file) &&
      typeof r?.size === "number" && r.size > 0 &&
      typeof r?.sha256 === "string" && SHA256.test(r.sha256) &&
      typeof r?.date === "string" && DATE.test(r.date) &&
      typeof r?.minimumSystem === "string",
  );
}

export async function releases(): Promise<Release[]> {
  try {
    const raw = await readFile(path.join(process.cwd(), "public", "releases.json"), "utf8");
    return validReleases(JSON.parse(raw));
  } catch {
    return [];
  }
}

/** The release the site offers: none while downloads are closed (see DOWNLOADS_OPEN). */
export async function latestRelease(): Promise<Release | null> {
  if (!DOWNLOADS_OPEN) return null;
  return (await releases())[0] ?? null;
}

/** Relative on purpose: nginx serves the DMGs from the same host as the page, so the link cannot
    point at a wrong or stale domain. */
export function downloadURL(release: Release): string {
  return `${RELEASES_PATH}${release.file}`;
}

export function formatSize(bytes: number): string {
  return `${(bytes / 1_000_000).toFixed(1)} MB`;
}

export function formatDate(iso: string): string {
  return new Date(`${iso}T00:00:00Z`).toLocaleDateString("en-GB", { day: "numeric", month: "long", year: "numeric", timeZone: "UTC" });
}
