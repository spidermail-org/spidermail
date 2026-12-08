import { getPurchase, TRANSACTION_ID, verifyWebhook } from "@/lib/paddle";
import { recordSale } from "@/lib/sales";

/**
 * Paddle calls this when a transaction completes. It only counts the sale (the count decides the
 * price tier). The signature is checked, and then Paddle itself is asked about the transaction, so
 * a forged or replayed request cannot move the count. Licence keys are not made here: the buyer's
 * page asks /api/license, which checks the purchase with Paddle again.
 */
export async function POST(request: Request) {
  const raw = await request.text();
  if (!verifyWebhook(raw, request.headers.get("paddle-signature"), process.env.PADDLE_WEBHOOK_SECRET || "")) {
    return new Response("bad signature", { status: 401 });
  }
  let event: { event_type?: string; data?: { id?: string } };
  try {
    event = JSON.parse(raw);
  } catch {
    return new Response("bad body", { status: 400 });
  }
  const id = event.data?.id || "";
  if (event.event_type !== "transaction.completed" || !TRANSACTION_ID.test(id)) return new Response("ignored");
  const purchase = await getPurchase(id);
  // No answer from Paddle: say so, and Paddle sends the event again later.
  if (!purchase) return new Response("could not confirm", { status: 503 });
  if (purchase.paid && purchase.isLicense) await recordSale(purchase.id);
  return new Response("ok");
}
