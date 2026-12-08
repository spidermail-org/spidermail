import { createHmac, timingSafeEqual } from "node:crypto";

import { PADDLE_API, licensePriceIds } from "./pricing";

/** Facts from developer.paddle.com, read 2026-12-08: endpoints, statuses, the signature scheme. */

export const TRANSACTION_ID = /^txn_[a-z0-9]{20,40}$/;

export type Purchase = { id: string; paid: boolean; isLicense: boolean };

/** Asks Paddle about one transaction. Null when it does not exist or Paddle cannot be reached. */
export async function getPurchase(transactionId: string): Promise<Purchase | null> {
  const key = process.env.PADDLE_API_KEY;
  if (!key || !TRANSACTION_ID.test(transactionId)) return null;
  let response: Response;
  try {
    response = await fetch(`${PADDLE_API}/transactions/${transactionId}`, {
      headers: { Authorization: `Bearer ${key}` },
      cache: "no-store",
      signal: AbortSignal.timeout(10_000),
    });
  } catch {
    return null;
  }
  if (!response.ok) return null;
  const body = (await response.json()) as { data?: { id?: string; status?: string; items?: { price?: { id?: string } }[] } };
  const data = body.data;
  if (!data?.id) return null;
  const ours = licensePriceIds();
  return {
    id: data.id,
    // "paid": fully paid, not yet processed by Paddle; "completed": paid and processed.
    paid: data.status === "completed" || data.status === "paid",
    isLicense: (data.items || []).some((i) => i.price?.id !== undefined && ours.has(i.price.id)),
  };
}

/**
 * Paddle-Signature is `ts=<seconds>;h1=<hex>`; h1 is HMAC-SHA256 of `<ts>:<raw body>` with the
 * notification destination's secret. Old timestamps are refused so a captured request cannot be
 * replayed later.
 */
export function verifyWebhook(rawBody: string, header: string | null, secret: string, now = Date.now()): boolean {
  if (!header || !secret) return false;
  const parts = new Map(header.split(";").map((p) => p.split("=", 2) as [string, string]));
  const ts = parts.get("ts");
  const h1 = parts.get("h1");
  if (!ts || !h1 || !/^\d+$/.test(ts) || !/^[0-9a-f]{64}$/.test(h1)) return false;
  if (Math.abs(now / 1000 - Number(ts)) > 300) return false;
  const expected = createHmac("sha256", secret).update(`${ts}:${rawBody}`, "utf8").digest();
  return timingSafeEqual(expected, Buffer.from(h1, "hex"));
}
