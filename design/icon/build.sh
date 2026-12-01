#!/bin/zsh
# Regenerates the icon SVGs and the app's icon set from design/icon/make-icon.py.
# Three drawings, by size: tiny (16 px, envelope only), small (32 px, a simplified web), full (64 px and up).
set -euo pipefail
cd "$(dirname "$0")"
python3 make-icon.py
TOOL="$(mktemp -d)/render"
swiftc -O render.swift -o "$TOOL"
SET=../../App/SpiderMail/Assets.xcassets/AppIcon.appiconset
mkdir -p "$SET"
"$TOOL" icon-tiny.svg "$SET/icon-16.png" 16
"$TOOL" icon-small.svg "$SET/icon-32.png" 32
for px in 64 128 256 512 1024; do "$TOOL" icon.svg "$SET/icon-$px.png" $px; done
"$TOOL" icon.svg preview/icon-1024.png 1024
echo "app icon set written to $SET"
