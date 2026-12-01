#!/bin/zsh
# Builds a release: tests, Release archive signed with Developer ID, an audit of what we ship,
# a signed .dmg, and (when NOTARY_PROFILE is set) notarization + stapling.
#
#   dev/release.sh                          # everything except notarization
#   NOTARY_PROFILE=spider-notary dev/release.sh
#
# One-time notarization setup (you type the app-specific password; it goes to the Keychain):
#   xcrun notarytool store-credentials spider-notary --apple-id <your Apple ID> --team-id <team>
#
# Output: .build/release/SpiderMail-<version>.dmg and its SHA-256.
set -euo pipefail
cd "${0:A:h}/.."
ROOT=$PWD
OUT=$ROOT/.build/release
APP_NAME="Spider Mail"
ALLOWED_ENTITLEMENTS=(
  com.apple.security.app-sandbox
  com.apple.security.files.user-selected.read-write
  com.apple.security.network.client
  com.apple.security.network.server
)

step() { print -P "%B==> $1%b"; }
fail() { print -P "%F{red}release: $1%f" >&2; exit 1; }

TEAM=$(sed -nE 's/^DEVELOPMENT_TEAM *= *([A-Z0-9]+).*/\1/p' App/Signing.xcconfig 2>/dev/null || true)
[[ -n "$TEAM" && "$TEAM" != YOUR_TEAM_ID ]] || fail "set DEVELOPMENT_TEAM in App/Signing.xcconfig"
# SHA-1 of the Developer ID certificate for this team (unambiguous even with several certificates).
IDENTITY=$(security find-identity -v -p codesigning | grep "Developer ID Application: .*($TEAM)" | head -1 | awk '{print $2}')
[[ -n "$IDENTITY" ]] || fail "no 'Developer ID Application' certificate for team $TEAM in the Keychain"

DIRTY=0
if [[ -n "$(git status --porcelain)" ]]; then
  [[ "${ALLOW_DIRTY:-}" == 1 ]] || fail "uncommitted changes (ALLOW_DIRTY=1 to build anyway; such a build is never published)"
  DIRTY=1
fi

step "Tests"
# Judged by the exit status, not by looking for marks in the output: a crash or a build error
# prints no failed-test line at all.
TESTLOG="$ROOT/.build/release-tests.log"
if ! swift test > "$TESTLOG" 2>&1; then
  grep -E "✘|error:" "$TESTLOG" | head -30
  fail "tests failed (log: $TESTLOG)"
fi
grep -E "^✔ Test run with" "$TESTLOG" || fail "tests ran but reported no results (log: $TESTLOG)"

step "Archive (Release, Developer ID)"
rm -rf "$OUT" && mkdir -p "$OUT"
(cd App && xcodegen -q)
xcodebuild -project App/SpiderMail.xcodeproj -scheme SpiderMail -configuration Release \
  -archivePath "$OUT/SpiderMail.xcarchive" -derivedDataPath "$ROOT/.build/xcode-release" archive \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM" \
  OTHER_CODE_SIGN_FLAGS=--timestamp > "$OUT/archive.log" 2>&1 || { tail -30 "$OUT/archive.log"; fail "archive failed (log: $OUT/archive.log)"; }

step "Export"
cat > "$OUT/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
  <key>teamID</key><string>$TEAM</string>
</dict></plist>
EOF
xcodebuild -exportArchive -archivePath "$OUT/SpiderMail.xcarchive" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" > "$OUT/export.log" 2>&1 || { tail -30 "$OUT/export.log"; fail "export failed (log: $OUT/export.log)"; }
APP="$OUT/export/$APP_NAME.app"
[[ -d "$APP" ]] || fail "exported app not found"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")

step "Audit $APP_NAME $VERSION"
codesign --verify --deep --strict "$APP" || fail "signature does not verify"
INFO=$(codesign -dvv "$APP" 2>&1)
print -r -- "$INFO" | grep -q "^Authority=Developer ID Application: .*($TEAM)" || fail "not signed with Developer ID for $TEAM"
print -r -- "$INFO" | grep -q "^Timestamp=" || fail "no secure timestamp (notarization requires one)"
print -r -- "$INFO" | grep -qE "flags=.*runtime" || fail "hardened runtime is off"
ENTS=($(codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -convert xml1 -o - - \
  | sed -nE 's#.*<key>(.*)</key>.*#\1#p' | sort))
EXPECTED=(${(o)ALLOWED_ENTITLEMENTS})
[[ "${ENTS[*]}" == "${EXPECTED[*]}" ]] || fail "entitlements differ from the allowed set:
  shipped:  ${ENTS[*]}
  allowed:  ${EXPECTED[*]}"
# Only code we expect: the app, SQLCipher (encrypted store), Swift's back-deploy runtime, and the
# `spider` terminal launcher script.
# Anything else (a helper tool, an SDK someone added) fails the release.
EXTRA=$(cd "$APP/Contents" && find . -type f \( -perm -u+x -o -name "*.dylib" \) \
  ! -path "./MacOS/$APP_NAME" ! -path "./Frameworks/SQLCipher.framework/*" ! -path "./Frameworks/libswift*.dylib" \
  ! -path "./Resources/spider" | head)
# The terminal launcher is a shell script (App/SpiderMail/Launcher/spider), not compiled code.
head -1 "$APP/Contents/Resources/spider" | grep -qx '#!/bin/sh' || fail "Resources/spider is not the launcher shell script"
[[ -z "$EXTRA" ]] || fail "unexpected executables in the bundle:
$EXTRA"
for code in "$APP"/Contents/Frameworks/*(N); do
  [[ "$(codesign -dvv "$code" 2>&1)" == *$'\n'"TeamIdentifier=$TEAM"* ]] || fail "$(basename $code) is not signed by team $TEAM"
done
print "  signed by Developer ID ($TEAM), timestamped, hardened runtime, entitlements: ${ENTS[*]}"

step "Disk image"
DMG="$OUT/SpiderMail-$VERSION.dmg"
STAGE="$OUT/dmg"
mkdir -p "$STAGE" && cp -R "$APP" "$STAGE/" && ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
codesign --sign "$IDENTITY" --timestamp "$DMG"
rm -rf "$STAGE"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  step "Notarize (uploads the .dmg to Apple)"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait | tee "$OUT/notary.log"
  grep -q "status: Accepted" "$OUT/notary.log" || fail "notarization was not accepted (see: xcrun notarytool log <id> --keychain-profile $NOTARY_PROFILE)"
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature -v "$DMG" || fail "Gatekeeper rejects the .dmg"

  # The site lists only builds that anyone can rebuild from a commit.
  [[ "$DIRTY" == 0 ]] || { print "\nNotarized, but built from uncommitted changes: not added to the site's release list."; exit 0; }

  step "Publish to the site's release list"
  # Only a notarized build gets here. The DMG is kept in releases/ (gitignored) for upload, and
  # web/public/releases.json gains the entry the download page reads; deploy the site after
  # copying the DMG to the server (see web/CLAUDE.md).
  mkdir -p "$ROOT/releases"
  cp "$DMG" "$ROOT/releases/"
  BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$APP/Contents/Info.plist")
  MINOS=$(/usr/libexec/PlistBuddy -c "Print LSMinimumSystemVersion" "$APP/Contents/Info.plist")
  python3 - "$ROOT/web/public/releases.json" "$VERSION" "$BUILD" "$(basename "$DMG")" "$(stat -f %z "$DMG")" \
      "$(shasum -a 256 "$DMG" | cut -d' ' -f1)" "$(date +%Y-%m-%d)" "$MINOS" <<'PY'
import json, sys
path, version, build, file, size, sha, date, minos = sys.argv[1:]
try:
    data = json.load(open(path))
except FileNotFoundError:
    data = {"releases": []}
releases = [r for r in data.get("releases", []) if r.get("version") != version]
releases.insert(0, {"version": version, "build": build, "file": file, "size": int(size),
                    "sha256": sha, "date": date, "minimumSystem": minos})
json.dump({"releases": releases}, open(path, "w"), indent=2)
open(path, "a").write("\n")
PY
  print "  releases/$(basename "$DMG") and web/public/releases.json updated"
else
  print -P "%F{yellow}Not notarized (NOTARY_PROFILE unset): Gatekeeper will block this .dmg on other Macs.%f"
fi

step "Done"
print "  $DMG"
print "  SHA-256 $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
