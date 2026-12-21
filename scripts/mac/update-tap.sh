#!/bin/bash
# Points the Homebrew cask in gilador/homebrew-tap at the published release v<version>.
set -euo pipefail
cd "${GAS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"

DRY_RUN=0
if [ "${1:-}" = "--dry-run" ]; then DRY_RUN=1; shift; fi
VERSION="${1:?usage: scripts/mac/update-tap.sh [--dry-run] <version>   (set GH_TOKEN to use another gh account)}"
TAP="${GAS_TAP:-gilador/homebrew-tap}"
CASK="Casks/gas.rb"
DMG="dist/gas-$VERSION.dmg"
fail() { echo "update-tap.sh: $1" >&2; exit 1; }

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "version must look like 1.2.3"
[ -f "$DMG" ] || fail "$DMG not found. Run scripts/mac/package.sh all first."
if command -v shasum >/dev/null 2>&1; then
  SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
else
  SHA=$(sha256sum "$DMG" | cut -d' ' -f1)
fi

FILE_SHA=$(gh api "repos/$TAP/contents/$CASK" --jq .sha) || fail "can't read $CASK in $TAP"
CURRENT=$(gh api "repos/$TAP/contents/$CASK" --jq .content | base64 --decode)
UPDATED=$(printf '%s\n' "$CURRENT" | sed -E "s/^  version \"[^\"]*\"/  version \"$VERSION\"/; s/^  sha256 \"[^\"]*\"/  sha256 \"$SHA\"/")
grep -q "^  version \"$VERSION\"" <<<"$UPDATED" && grep -q "^  sha256 \"$SHA\"" <<<"$UPDATED" || fail "$CASK has no version or sha256 line to update"
[ "$UPDATED" != "$CURRENT" ] || { echo "update-tap.sh: $TAP already points at $VERSION" >&2; exit 0; }

if [ "$DRY_RUN" = 1 ]; then
  echo "update-tap.sh: dry run for $TAP, new lines in $CASK:" >&2
  echo "  version \"$VERSION\"" >&2
  echo "  sha256 \"$SHA\"" >&2
  echo "update-tap.sh: nothing was written" >&2
  exit 0
fi

gh api -X PUT "repos/$TAP/contents/$CASK" \
  -f message="feat(cask): gas $VERSION" \
  -f content="$(printf '%s\n' "$UPDATED" | base64 | tr -d '\n')" \
  -f sha="$FILE_SHA" --jq .commit.sha >/dev/null
echo "update-tap.sh: $TAP now installs gas $VERSION" >&2
