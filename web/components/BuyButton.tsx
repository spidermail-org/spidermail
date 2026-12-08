"use client";

import { useState } from "react";

type PaddleEvent = { name?: string; data?: { transaction_id?: string } };
type PaddleGlobal = {
  Environment: { set: (env: string) => void };
  Initialize: (options: { token: string; eventCallback?: (event: PaddleEvent) => void }) => void;
  Checkout: { open: (options: { items: { priceId: string; quantity: number }[]; settings?: Record<string, string> }) => void };
};

declare global {
  interface Window { Paddle?: PaddleGlobal; __paddleReady?: boolean }
}

const SCRIPT = "https://cdn.paddle.com/paddle/v2/paddle.js";

/* Paddle's script is fetched only when this button is pressed, so reading the pricing page loads
   nothing from Paddle. After payment the buyer goes to /license with the transaction ID, where the
   key is shown. */
function loadPaddle(token: string, sandbox: boolean): Promise<PaddleGlobal> {
  return new Promise((resolve, reject) => {
    const ready = () => {
      const paddle = window.Paddle;
      if (!paddle) return reject(new Error("Paddle did not load"));
      if (!window.__paddleReady) {
        if (sandbox) paddle.Environment.set("sandbox");
        paddle.Initialize({
          token,
          eventCallback: (event) => {
            const txn = event.data?.transaction_id;
            // A full page load on purpose: it also closes Paddle's overlay.
            // eslint-disable-next-line @next/next/no-location-assign-relative-destination
            if (event.name === "checkout.completed" && txn) window.location.assign(`/license?txn=${encodeURIComponent(txn)}`);
          },
        });
        window.__paddleReady = true;
      }
      resolve(paddle);
    };
    if (window.Paddle) return ready();
    const script = document.createElement("script");
    script.src = SCRIPT;
    script.onload = ready;
    script.onerror = () => reject(new Error("Paddle did not load"));
    document.head.appendChild(script);
  });
}

export default function BuyButton({ token, sandbox, priceId, label }: { token: string; sandbox: boolean; priceId: string; label: string }) {
  const [state, setState] = useState<"idle" | "loading" | "failed">("idle");

  async function buy() {
    setState("loading");
    try {
      const paddle = await loadPaddle(token, sandbox);
      paddle.Checkout.open({ items: [{ priceId, quantity: 1 }], settings: { displayMode: "overlay" } });
      setState("idle");
    } catch {
      setState("failed");
    }
  }

  return (
    <div>
      <button type="button" onClick={buy} disabled={state === "loading"} className="btn btn-primary w-full px-6 py-3.5 text-[16.5px] disabled:opacity-60">
        {state === "loading" ? "Opening checkout…" : label}
      </button>
      {state === "failed" && (
        <p role="alert" className="type-body mt-3 text-[13px] text-ink-secondary">
          The checkout could not be loaded. A content blocker may be stopping cdn.paddle.com; allow it for this page and try again.
        </p>
      )}
    </div>
  );
}
