#!/bin/sh
# Opens the debug build on the made-up demo mailbox (dev/seed-demo.py), in its own profile: its own
# store and account list, so none of your real accounts or mail can appear. Extra arguments go to
# the app (for example --tui). See dev/demo-video.md.
set -eu
cd "$(dirname "$0")/.."
export SPIDER_DEV_PROFILE=demo
export SPIDER_DEV_IMAP_HOST=127.0.0.1 SPIDER_DEV_IMAP_PORT=3143 SPIDER_DEV_IMAP_SECURITY=plain SPIDER_DEV_SMTP_PORT=3025
# GreenMail creates a mailbox on first delivery with the address as its password. Test server only.
export SPIDER_DEV_IMAP_USER=alex@spider.test SPIDER_DEV_IMAP_PASS=alex@spider.test
export SPIDER_DEV_IMAP_USER2=alex@studio.test SPIDER_DEV_IMAP_PASS2=alex@studio.test
exec ".build/xcode/Build/Products/Debug/Spider Mail.app/Contents/MacOS/Spider Mail" "$@"
