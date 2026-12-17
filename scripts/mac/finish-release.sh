#!/bin/bash
# Publishes the draft release v<version> as the latest once it has the Mac and Windows files, then updates the Homebrew tap.
# With --win-only it publishes a draft of only the Windows files, never as the latest.
set -euo pipefail
cd "$(dirname "$0")/../.."

USAGE="usage: scripts/mac/finish-release.sh [--dry-run] [--mac-only | --win-only] <version>   (--mac-only, --win-only: only with the owner's OK; set GH_TOKEN to use another gh account)"
DRY_RUN=0
MAC_ONLY=0
WIN_ONLY=0
VERSION=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --mac-only) MAC_ONLY=1; shift ;;
    --win-only) WIN_ONLY=1; shift ;;
    -h|--help) echo "$USAGE"; exit 0 ;;
    -*) echo "finish-release.sh: unknown option $1" >&2; echo "$USAGE" >&2; exit 1 ;;
    *) VERSION="$1"; shift ;;
  esac
done
[ -n "$VERSION" ] || { echo "$USAGE" >&2; exit 1; }

fail() { echo "finish-release.sh: $*" >&2; exit 1; }

[ "$MAC_ONLY$WIN_ONLY" != 11 ] || fail "--mac-only and --win-only can't be used together"

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "version '$VERSION' must look like 1.0.26"
TAG="v$VERSION"
REPO="${GAS_REPO:-gilador/gas}"
MAC_FILES=("gas-$VERSION.dmg" "gas-$VERSION.pkg" "gas-$VERSION.pkg.sha256")
WINDOWS_FILES=("gas-$VERSION-windows-x64.exe" "gas-$VERSION-windows-x64.exe.sha256")

command -v gh >/dev/null 2>&1 || fail "gh not found. Install it: brew install gh"
PERMISSION=$(gh repo view "$REPO" --json viewerPermission --jq .viewerPermission 2>/dev/null || true)
[ "$PERMISSION" = "ADMIN" ] || fail "only repo admins release; the gh account has ${PERMISSION:-no} permission on $REPO. Set GH_TOKEN for an admin account."

DRAFT=$(gh release view "$TAG" --repo "$REPO" --json isDraft --jq .isDraft 2>/dev/null) || fail "no release for $TAG on $REPO. Make it first with scripts/mac/release.sh."
[ "$DRAFT" = "true" ] || fail "the release $TAG is already published. Check it with: gh release view $TAG --repo $REPO"
URL=$(gh release view "$TAG" --repo "$REPO" --json url --jq .url)
ASSETS=$(gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[].name' | sort)
echo "finish-release.sh: draft $TAG ($URL) has $(grep -c . <<<"$ASSETS" || true) file(s):" >&2
sed 's/^/  /' <<<"$ASSETS" >&2

has() { grep -qxF "$1" <<<"$ASSETS"; }
MISSING_MAC=()
for name in "${MAC_FILES[@]}"; do has "$name" || MISSING_MAC+=("$name"); done
MISSING_WINDOWS=()
for name in "${WINDOWS_FILES[@]}"; do has "$name" || MISSING_WINDOWS+=("$name"); done
EXTRA=$(grep -vxF -e "${MAC_FILES[0]}" -e "${MAC_FILES[1]}" -e "${MAC_FILES[2]}" -e "${WINDOWS_FILES[0]}" -e "${WINDOWS_FILES[1]}" <<<"$ASSETS" | grep . || true)

[ -z "$EXTRA" ] || fail "the draft has files that do not belong to it: $(tr '\n' ' ' <<<"$EXTRA")Remove them on GitHub first."

if [ "$WIN_ONLY" = 1 ]; then
  [ ${#MISSING_MAC[@]} -eq 3 ] || fail "--win-only publishes only a draft without Mac files, but this one has some. Use it only for a Windows-only release, with the owner's OK."
  [ ${#MISSING_WINDOWS[@]} -eq 0 ] || fail "the Windows files are missing: ${MISSING_WINDOWS[*]}. On the Windows PC run scripts/windows/publish.ps1 -Tag $TAG, then try again."
  echo "finish-release.sh: --win-only: publishing a Windows-only release, not as the latest" >&2
  if [ "$DRY_RUN" = 1 ]; then
    echo "finish-release.sh: would run: gh release edit $TAG --repo $REPO --draft=false --latest=false" >&2
    echo "finish-release.sh: dry run, nothing changed" >&2
    exit 0
  fi
  PREV_LATEST=$(gh release view --repo "$REPO" --json tagName --jq .tagName 2>/dev/null || true)
  # A latest release without a pkg would break every Mac's update check and the Homebrew download.
  gh release edit "$TAG" --repo "$REPO" --draft=false --latest=false >/dev/null
  DRAFT=$(gh release view "$TAG" --repo "$REPO" --json isDraft --jq .isDraft 2>/dev/null || true)
  [ "$DRAFT" = "false" ] || fail "gh release edit ran, but $TAG does not read as published. Check $URL"
  LATEST=$(gh release view --repo "$REPO" --json tagName --jq .tagName 2>/dev/null || true)
  [ "$LATEST" != "$TAG" ] || fail "$TAG is published but became the latest release, so Macs can't update. Fix it at once: gh release edit ${PREV_LATEST:-<previous tag>} --repo $REPO --latest"
  echo "finish-release.sh: $TAG is published as a Windows-only release; the latest release is still ${LATEST:-none}: $URL" >&2
  exit 0
fi

[ ${#MISSING_MAC[@]} -eq 0 ] || fail "the draft lacks Mac files: ${MISSING_MAC[*]}. Upload them with: gh release upload $TAG dist/<file> --repo $REPO"
if [ ${#MISSING_WINDOWS[@]} -eq 2 ] && [ "$MAC_ONLY" = 1 ]; then
  echo "finish-release.sh: --mac-only: publishing without the Windows files" >&2
elif [ ${#MISSING_WINDOWS[@]} -gt 0 ]; then
  fail "the Windows files are missing: ${MISSING_WINDOWS[*]}. On the Windows PC run scripts/windows/publish.ps1 -Tag $TAG, then try again. Publish without them (--mac-only) only with the owner's OK."
fi

[ -f "dist/gas-$VERSION.dmg" ] || fail "dist/gas-$VERSION.dmg not found; the Homebrew tap needs it. Run this on the Mac that made the release."
(cd dist && shasum -a 256 -c "gas-$VERSION.pkg.sha256") >&2 || fail "dist/gas-$VERSION.pkg does not match dist/gas-$VERSION.pkg.sha256"

if [ "$DRY_RUN" = 1 ]; then
  echo "finish-release.sh: would run: gh release edit $TAG --repo $REPO --draft=false --latest" >&2
  echo "finish-release.sh: would run: scripts/mac/update-tap.sh $VERSION" >&2
  echo "finish-release.sh: dry run, nothing changed" >&2
  exit 0
fi

gh release edit "$TAG" --repo "$REPO" --draft=false --latest >/dev/null
DRAFT=$(gh release view "$TAG" --repo "$REPO" --json isDraft --jq .isDraft 2>/dev/null || true)
[ "$DRAFT" = "false" ] || fail "gh release edit ran, but $TAG does not read as published. Check $URL"
LATEST=$(gh release view --repo "$REPO" --json tagName --jq .tagName 2>/dev/null || true)
[ "$LATEST" = "$TAG" ] || fail "$TAG is published, but the latest release reads as ${LATEST:-none}. Fix it on GitHub, then run: scripts/mac/update-tap.sh $VERSION"
URL=$(gh release view "$TAG" --repo "$REPO" --json url --jq .url)
echo "finish-release.sh: $TAG is published as the latest release: $URL" >&2

scripts/mac/update-tap.sh "$VERSION" || fail "the release is out, but the Homebrew tap wasn't updated. Run: scripts/mac/update-tap.sh $VERSION"
