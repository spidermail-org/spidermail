import { licenseKey } from "@/lib/license";
import { getPurchase, TRANSACTION_ID } from "@/lib/paddle";
import { recordSale } from "@/lib/sales";

/**
 * The licence key for a purchase: GET /api/license?txn=txn_... The transaction ID is the secret
 * here (Paddle makes it, long and random, and prints it on the receipt). Paddle is asked each time
 * whether that transaction is a paid licence purchase; the key is then derived, not looked up.
 */
export async function GET(request: Request) {
  const txn = new URL(request.url).searchParams.get("txn") || "";
  const headers = { "Cache-Control": "no-store" };
  if (!TRANSACTION_ID.test(txn)) return Response.json({ status: "invalid" }, { status: 400, headers });
  const purchase = await getPurchase(txn);
  if (!purchase || !purchase.isLicense) return Response.json({ status: "not-found" }, { status: 404, headers });
  if (!purchase.paid) return Response.json({ status: "pending" }, { headers });
  const key = licenseKey(purchase.id, new Date());
  if (!key) return Response.json({ status: "unavailable" }, { status: 503, headers });
  // Also count it here, in case the webhook has not arrived (counting is by ID, so never twice).
  await recordSale(purchase.id).catch(() => {});
  return Response.json({ status: "ready", key }, { headers });
}
