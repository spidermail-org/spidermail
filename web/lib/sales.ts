import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { dirname } from "node:path";

/**
 * Which purchases have been counted: the transaction IDs of completed licence sales, in one small
 * JSON file on the container's data volume. The count decides the price tier. IDs make a repeated
 * webhook harmless; nothing about the buyer is stored.
 */
const FILE = process.env.SALES_FILE || "/data/sales.json";

let queue: Promise<unknown> = Promise.resolve();

async function read(): Promise<string[]> {
  try {
    const parsed: unknown = JSON.parse(await readFile(/*turbopackIgnore: true*/ FILE, "utf8"));
    return Array.isArray(parsed) ? parsed.filter((x): x is string => typeof x === "string") : [];
  } catch {
    return [];
  }
}

export async function soldCount(): Promise<number> {
  return (await read()).length;
}

/** Counts `transactionId` once. Writes go one at a time, through a temporary file. */
export function recordSale(transactionId: string): Promise<void> {
  const run = queue.then(async () => {
    const ids = await read();
    if (ids.includes(transactionId)) return;
    ids.push(transactionId);
    await mkdir(/*turbopackIgnore: true*/ dirname(FILE), { recursive: true });
    await writeFile(/*turbopackIgnore: true*/ `${FILE}.tmp`, JSON.stringify(ids), { mode: 0o600 });
    await rename(/*turbopackIgnore: true*/ `${FILE}.tmp`, /*turbopackIgnore: true*/ FILE);
  });
  queue = run.catch(() => {});
  return run;
}
