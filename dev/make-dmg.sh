#!/bin/zsh
# Makes the disk image people install from: the app on the left, the Applications folder on the
# right, and design/dmg/background.tiff (an arrow between them) as the window background.
#
#   dev/make-dmg.sh "<path to Spider Mail.app>" "<volume name>" "<output .dmg>"
#
# The window layout lives in the volume's .DS_Store, which only Finder writes: the image is first
# made writable and mounted, Finder is told how to arrange it (macOS asks once to let the terminal
# control Finder), then it is compressed. If Finder cannot be scripted the image is still made,
# plain, and this prints a warning. Signing and notarization are dev/release.sh's job.
set -euo pipefail
APP=$1; VOLNAME=$2; OUT=$3
ROOT="${0:A:h}/.."
BACKGROUND="$ROOT/design/dmg/background.tiff"
[[ -d "$APP" && -f "$BACKGROUND" ]] || { print "make-dmg: missing app or $BACKGROUND" >&2; exit 1; }
[[ ! -e "/Volumes/$VOLNAME" ]] || { print "make-dmg: /Volumes/$VOLNAME is mounted; eject it first" >&2; exit 1; }

WORK=$(mktemp -d)
STAGE="$WORK/stage"; RW="$WORK/rw.dmg"
MOUNTED=""
cleanup() { [[ -z "$MOUNTED" ]] || hdiutil detach -quiet -force "$MOUNTED" 2>/dev/null || true; rm -rf "$WORK"; }
trap cleanup EXIT

mkdir -p "$STAGE/.background"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp "$BACKGROUND" "$STAGE/.background/background.tiff"

# Room for the files plus Finder's .DS_Store.
SIZE_MB=$(( $(du -sm "$STAGE" | cut -f1) + 20 ))
hdiutil create -quiet -volname "$VOLNAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size ${SIZE_MB}m "$RW"
MOUNTED=$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | sed -n 's|.*\(/Volumes/.*\)$|\1|p' | head -1)
[[ -n "$MOUNTED" ]] || { print "make-dmg: could not mount the image" >&2; exit 1; }

# Positions are icon centres in the 660 x 400 window, matching design/dmg/make-background.py.
if osascript <<OSA
tell application "Finder"
  tell disk "$VOLNAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {200, 140, 860, 568}
    set opts to icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 120
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "${APP:t}" of container window to {170, 180}
    set position of item "Applications" of container window to {490, 180}
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
OSA
then
  # Finder writes .DS_Store a moment after the window closes.
  for i in {1..20}; do [[ -s "$MOUNTED/.DS_Store" ]] && break; sleep 0.5; done
  [[ -s "$MOUNTED/.DS_Store" ]] || print -P "%F{yellow}make-dmg: Finder wrote no layout; the window will be plain.%f" >&2
else
  print -P "%F{yellow}make-dmg: Finder could not be scripted; the window will be plain.%f" >&2
fi
rm -rf "$MOUNTED/.fseventsd" "$MOUNTED/.Trashes" 2>/dev/null || true
sync
hdiutil detach -quiet "$MOUNTED" || hdiutil detach -quiet -force "$MOUNTED"
MOUNTED=""
rm -f "$OUT"
hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT"
