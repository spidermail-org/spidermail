#!/usr/bin/env node
// Makes the Ed25519 key pair for licence keys. Run it once, on the server, in web/:
//
//   node scripts/make-license-keypair.mjs >> .env.local
//
// The private half goes to stdout as a LICENSE_PRIVATE_KEY line (so it lands in .env.local and is
// never shown on screen); the public half is printed on stderr. Put the public half in the app's
// App/Signing.xcconfig as SPIDER_LICENSE_PUBLIC_KEY. Keep a backup of the private line somewhere
// safe: without it no new keys can be made, and replacing it invalidates every key already sold.
import { generateKeyPairSync } from "node:crypto";

if (process.stdout.isTTY) {
  console.error("Refusing to print the private key on screen. Run:  node scripts/make-license-keypair.mjs >> .env.local");
  process.exit(1);
}
const { publicKey, privateKey } = generateKeyPairSync("ed25519");
const seed = privateKey.export({ format: "der", type: "pkcs8" }).subarray(-32).toString("hex");
const pub = publicKey.export({ format: "der", type: "spki" }).subarray(-32).toString("hex");
process.stdout.write(`\nLICENSE_PRIVATE_KEY=${seed}\n`);
console.error(`Public key (for App/Signing.xcconfig):\nSPIDER_LICENSE_PUBLIC_KEY = ${pub}`);
