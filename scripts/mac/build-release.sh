#!/bin/bash
# Builds a Release gas.app, signs it, and prints the path of the signed bundle.
set -euo pipefail
cd "$(dirname "$0")/../.."
DERIVED=build-release
STAGE=dist/stage
mkdir -p dist
rm -rf "$STAGE"
echo "→ Building Release…" >&2
xcodegen generate >/dev/null
xcodebuild -project AgentUsage.xcodeproj -scheme AgentUsageApp -configuration Release \
  -destination 'platform=macOS' -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build 2>&1 | grep -E 'error:|BUILD' >&2 || true
APP="$DERIVED/Build/Products/Release/AgentUsageApp.app"
[ -d "$APP" ] || { echo "build failed: $APP missing" >&2; exit 1; }
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/gas.app"
KEY="${GAS_POSTHOG_KEY:-$(cat "${GAS_POSTHOG_KEY_FILE:-scripts/posthog-key.local}" 2>/dev/null || true)}"
KEY="$(printf '%s' "$KEY" | tr -d '[:space:]')"
[ -n "$KEY" ] || { echo "PostHog key missing: set GAS_POSTHOG_KEY or scripts/posthog-key.local" >&2; exit 1; }
/usr/libexec/PlistBuddy -c "Add :GASAnalyticsKey string $KEY" "$STAGE/gas.app/Contents/Info.plist"
if [ "${GAS_OFFICIAL_RELEASE:-}" = 1 ]; then
  /usr/libexec/PlistBuddy -c "Add :GASOfficialRelease bool true" "$STAGE/gas.app/Contents/Info.plist"
fi
IDENTITY="${SIGN_IDENTITY:-$(cat scripts/sign-identity.local 2>/dev/null || true)}"
IDENTITY="${IDENTITY:--}"
if [ "$IDENTITY" = "-" ]; then
  echo "→ Signing with ad-hoc" >&2
else
  echo "→ Signing with $IDENTITY" >&2
fi
codesign --force --deep --options runtime --sign "$IDENTITY" "$STAGE/gas.app" >&2
echo "$STAGE/gas.app"
