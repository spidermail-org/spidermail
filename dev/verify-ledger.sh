#!/bin/sh
# Verifies the network ledger against the OS: runs the sync CLI, samples the remote endpoints of
# its open sockets with lsof while it runs, and fails if any endpoint is missing from the ledger
# the CLI prints. Uses the same SPIDER_IMAP_* environment as spider-spike (see CLAUDE.md).
#
#   SPIDER_IMAP_HOST=127.0.0.1 SPIDER_IMAP_PORT=3143 SPIDER_IMAP_SECURITY=plain \
#   SPIDER_IMAP_USER=alice@spider.test SPIDER_IMAP_PASS=alice dev/verify-ledger.sh
set -eu
cd "$(dirname "$0")/.."
swift build -q --product spider-spike
BIN="$(swift build --show-bin-path)/spider-spike"
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT

"$BIN" > "$OUT/run.txt" 2>&1 &
PID=$!
# Sample every 50 ms until the process exits: remote side of every TCP/UDP socket it holds.
while kill -0 "$PID" 2>/dev/null; do
  lsof -nP -a -p "$PID" -i 2>/dev/null | awk 'NR>1 {print $9}' | grep -- '->' | sed 's/.*->//' >> "$OUT/seen.txt" || true
  perl -e 'select(undef,undef,undef,0.05)'
done
wait "$PID" || { echo "spider-spike failed:"; cat "$OUT/run.txt"; exit 1; }

sort -u "$OUT/seen.txt" 2>/dev/null > "$OUT/seen-unique.txt" || true
grep '^LEDGER ' "$OUT/run.txt" | awk '{print $2}' | sort -u > "$OUT/ledger.txt"

# The ledger records host names; lsof shows addresses. Resolve ledger hosts to compare.
: > "$OUT/ledger-addrs.txt"
while read -r entry; do
  host=${entry%:*}; port=${entry##*:}
  for addr in $(dscacheutil -q host -a name "$host" 2>/dev/null | awk '/ip_address|ipv6_address/ {print $2}') "$host"; do
    case "$addr" in *:*) echo "[$addr]:$port" ;; *) echo "$addr:$port" ;; esac
  done
done < "$OUT/ledger.txt" | sort -u > "$OUT/ledger-addrs.txt"

echo "Ledger says:";       sed 's/^/  /' "$OUT/ledger.txt"
echo "OS saw sockets to:"; sed 's/^/  /' "$OUT/seen-unique.txt"
missing=$(comm -23 "$OUT/seen-unique.txt" "$OUT/ledger-addrs.txt" || true)
if [ -n "$missing" ]; then
  echo "FAIL: connections not in the ledger:"; echo "$missing" | sed 's/^/  /'; exit 1
fi
[ -s "$OUT/seen-unique.txt" ] || { echo "FAIL: no sockets observed; the check proved nothing"; exit 1; }
echo "OK: every socket the OS saw is in the ledger."
