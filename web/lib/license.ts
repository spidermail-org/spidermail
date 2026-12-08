import { createPrivateKey, sign } from "node:crypto";

/**
 * Makes the licence key the app checks (App: `License` in Sources/SpiderSync/License.swift):
 *   SM1-<base64url(payload JSON)>.<base64url(Ed25519 signature of those payload bytes)>
 * The payload holds only the purchase's transaction ID and the day the key was made. Nothing is
 * stored: a key is derived again whenever the buyer asks (a later day gives a different, equally
 * valid key for the same purchase).
 *
 * LICENSE_PRIVATE_KEY is the 32-byte seed as 64 hex digits, made by scripts/make-license-keypair.mjs.
 * It exists only in the server's .env.local. Whoever has it can make keys.
 */
const PKCS8_ED25519_PREFIX = Buffer.from("302e020100300506032b657004220420", "hex");

export function licenseKey(transactionId: string, issued: Date): string | null {
  const seed = process.env.LICENSE_PRIVATE_KEY || "";
  if (!/^[0-9a-f]{64}$/i.test(seed)) return null;
  const key = createPrivateKey({ key: Buffer.concat([PKCS8_ED25519_PREFIX, Buffer.from(seed, "hex")]), format: "der", type: "pkcs8" });
  const payload = Buffer.from(JSON.stringify({ v: 1, txn: transactionId, at: issued.toISOString().slice(0, 10) }), "utf8");
  return `SM1-${payload.toString("base64url")}.${sign(null, payload, key).toString("base64url")}`;
}
