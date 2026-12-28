#!/bin/bash
# Checks the gas.app inside a built dmg: ad-hoc signature, analytics key present, expected version.
set -euo pipefail

DMG="${1:?usage: scripts/mac/verify-app.sh <dmg> <version>}"
VERSION="${2:?usage: scripts/mac/verify-app.sh <dmg> <version>}"
fail() { echo "verify-app.sh: $1" >&2; exit 1; }

[ -f "$DMG" ] || fail "$DMG not found"

MOUNT=$(mktemp -d "${TMPDIR:-/tmp}/gas-verify.XXXXXX")
ATTACHED=0
cleanup() {
  if [ "$ATTACHED" = 1 ]; then hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true; fi
  rmdir "$MOUNT" 2>/dev/null || true
}
trap cleanup EXIT

if ! hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" "$DMG" >/dev/null 2>&1; then
  sleep 5
  hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" "$DMG" >/dev/null 2>&1 || fail "can't mount $DMG"
fi
ATTACHED=1

APP="$MOUNT/gas.app"
[ -d "$APP" ] || fail "gas.app not found in $DMG"

SIGINFO=$(codesign -dv "$APP" 2>&1) || fail "codesign can't read $APP"
grep -q '^Signature=adhoc$' <<<"$SIGINFO" || fail "the app is not signed ad-hoc"
TEAM=$(sed -n 's/^TeamIdentifier=//p' <<<"$SIGINFO")
[ -z "$TEAM" ] || [ "$TEAM" = "not set" ] || fail "the signature carries a team identifier"
echo "signature: ad-hoc, no team" >&2

PLIST="$APP/Contents/Info.plist"
KEY=$(/usr/libexec/PlistBuddy -c 'Print :GASAnalyticsKey' "$PLIST" 2>/dev/null) || KEY=""
[ -n "$KEY" ] || fail "Info.plist has no GASAnalyticsKey"
echo "analytics key: present" >&2

FOUND=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST" 2>/dev/null) || FOUND=""
[ "$FOUND" = "$VERSION" ] || fail "app version is '$FOUND', expected '$VERSION'"
echo "version: $VERSION" >&2

WANTED=dev
[ "${GAS_OFFICIAL_RELEASE:-}" != 1 ] || WANTED=official
OFFICIAL=$(/usr/libexec/PlistBuddy -c 'Print :GASOfficialRelease' "$PLIST" 2>/dev/null) || OFFICIAL=""
KIND=dev
[ "$OFFICIAL" != true ] || KIND=official
[ "$KIND" = "$WANTED" ] || fail "this is a $KIND build, expected $WANTED"
echo "build: $KIND" >&2
