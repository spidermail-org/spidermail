/**
 * Prices and the payment provider's settings. All of it comes from the server's environment at
 * request time (web/.env.local, never the repository), so no price is written in code and a tier
 * can be changed without a rebuild.
 *
 * PRICING_TIERS is JSON, cheapest first; the last tier has no seat limit:
 *   [{"seats":100,"usd":0,"priceId":"pri_..."},{"seats":400,"usd":0,"priceId":"pri_..."},{"seats":null,"usd":0,"priceId":"pri_..."}]
 * `usd` is what the page prints; what is charged is the Paddle price behind `priceId`, so the two
 * must be set together. Paddle adds tax and may show the buyer's own currency.
 */
export type Tier = { seats: number | null; usd: number; priceId: string };

export type TierView = Tier & {
  index: number;
  /** Seats of this tier already sold. */
  taken: number;
  /** Seats left, null when the tier has no limit. */
  left: number | null;
  state: "sold-out" | "current" | "later";
};

export const PADDLE_ENV: "sandbox" | "live" = process.env.PADDLE_ENV === "live" ? "live" : "sandbox";
export const PADDLE_API = PADDLE_ENV === "live" ? "https://api.paddle.com" : "https://sandbox-api.paddle.com";

export function tiers(): Tier[] {
  try {
    const parsed: unknown = JSON.parse(process.env.PRICING_TIERS || "[]");
    if (!Array.isArray(parsed)) return [];
    const out: Tier[] = [];
    for (const t of parsed) {
      const seats = t?.seats === null ? null : Number(t?.seats);
      const usd = Number(t?.usd);
      const priceId = String(t?.priceId || "");
      if (!/^pri_[a-z0-9]+$/.test(priceId) || !(usd > 0) || (seats !== null && !(Number.isInteger(seats) && seats > 0))) return [];
      out.push({ seats, usd, priceId });
    }
    // Only the last tier may be unlimited, or the ones after it could never be reached.
    if (out.slice(0, -1).some((t) => t.seats === null)) return [];
    return out;
  } catch {
    return [];
  }
}

/** Every Paddle price that buys a licence, whatever its tier. */
export function licensePriceIds(): Set<string> {
  return new Set(tiers().map((t) => t.priceId));
}

/** The tiers as the page shows them, for `sold` licences sold so far. */
export function tierViews(sold: number): TierView[] {
  let before = 0;
  let currentFound = false;
  return tiers().map((t, index) => {
    const taken = t.seats === null ? Math.max(0, sold - before) : Math.min(t.seats, Math.max(0, sold - before));
    const left = t.seats === null ? null : t.seats - taken;
    before += t.seats ?? 0;
    let state: TierView["state"] = "later";
    if (left === 0) state = "sold-out";
    else if (!currentFound) { state = "current"; currentFound = true; }
    return { ...t, index, taken, left, state };
  });
}

export function checkoutConfig() {
  const token = process.env.PADDLE_CLIENT_TOKEN || "";
  // A client-side token is public by design; an API key here would be a leak, so refuse one.
  if (!/^(test|live)_[a-z0-9]+$/i.test(token)) return null;
  return { token, sandbox: PADDLE_ENV === "sandbox" };
}

export function formatUSD(n: number): string {
  return Number.isInteger(n) ? `$${n}` : `$${n.toFixed(2)}`;
}
