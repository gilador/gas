#!/bin/bash
# Tags the pushed version-bump commit and creates the GitHub release v<version> as a draft with dist/gas-<version>.{pkg,dmg,pkg.sha256}.
set -euo pipefail
cd "$(dirname "$0")/../.."

USAGE="usage: scripts/mac/publish.sh [--notes-since <tag>] <version>   (set GH_TOKEN to publish with another gh account)"
NOTES_SINCE=""
VERSION=""
while [ $# -gt 0 ]; do
  case "$1" in
    --notes-since) [ $# -ge 2 ] || { echo "$USAGE" >&2; exit 1; }; NOTES_SINCE="$2"; shift 2 ;;
    -h|--help) echo "$USAGE"; exit 0 ;;
    *) VERSION="$1"; shift ;;
  esac
done
[ -n "$VERSION" ] || { echo "$USAGE" >&2; exit 1; }

fail() { echo "publish.sh: $*" >&2; exit 1; }

REPO="${GAS_REPO:-gilador/gas}"
TAG="v$VERSION"
FILES=("dist/gas-$VERSION.pkg" "dist/gas-$VERSION.dmg" "dist/gas-$VERSION.pkg.sha256")

for file in "${FILES[@]}"; do
  [ -f "$file" ] || fail "$file not found. Run scripts/mac/package.sh all first."
done
(cd dist && shasum -a 256 -c "gas-$VERSION.pkg.sha256") >&2

if gh release view "$TAG" --repo "$REPO" --json tagName >/dev/null 2>&1; then
  fail "a release for $TAG already exists on $REPO. Check it on GitHub; never delete or replace a published release without the owner's OK."
fi

HEAD_VERSION=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml | head -1)
[ "$HEAD_VERSION" = "$VERSION" ] || fail "project.yml at HEAD has version $HEAD_VERSION, not $VERSION. Check out the version-bump commit first."
git fetch -q origin main
git merge-base --is-ancestor HEAD origin/main || fail "HEAD ($(git rev-parse --short HEAD)) is not on origin/main. Push the version bump first."
COMMIT=$(git rev-parse HEAD)

REMOTE_TAG=$(git ls-remote --tags origin "refs/tags/$TAG" "refs/tags/$TAG^{}" | awk '{ if ($2 ~ /\^\{\}$/) p = $1; else t = $1 } END { print (p ? p : t) }')
if [ -z "$REMOTE_TAG" ]; then
  if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    [ "$(git rev-parse "$TAG^{commit}")" = "$COMMIT" ] || fail "a local tag $TAG points at another commit. Remove it: git tag -d $TAG"
  else
    git tag "$TAG" "$COMMIT"
  fi
  git push -q origin "refs/tags/$TAG"
elif [ "$REMOTE_TAG" != "$COMMIT" ]; then
  fail "the tag $TAG on origin points at ${REMOTE_TAG:0:7}, not at HEAD (${COMMIT:0:7}). Never re-tag without the owner's OK."
fi

if [ -n "$NOTES_SINCE" ]; then
  git rev-parse -q --verify "$NOTES_SINCE^{commit}" >/dev/null || fail "--notes-since $NOTES_SINCE is not a tag or commit in this repo. Run: git fetch --tags"
  PREV="$NOTES_SINCE"
else
  PREV=$(gh release view --repo "$REPO" --json tagName --jq .tagName 2>/dev/null || true)
  [ -n "$PREV" ] || PREV=$(git rev-list --max-parents=0 HEAD | tail -1)
fi
NOTES=$(mktemp)
scripts/release-notes.sh "$PREV" "$COMMIT" >"$NOTES"

URL=$(gh release create "$TAG" "${FILES[@]}" --repo "$REPO" --draft --verify-tag \
  --title "gas $VERSION" --notes-file "$NOTES")

cat >&2 <<EOF
publish.sh: draft release $TAG is ready; it is not published yet.
  tag:    $TAG on ${COMMIT:0:7} (pushed to origin)
  draft:  $URL
  files:  gas-$VERSION.pkg, gas-$VERSION.dmg, gas-$VERSION.pkg.sha256
  notes:  $PREV..$TAG
Next:
  1. On the Windows PC: git fetch --tags && git checkout $TAG, then scripts/windows/publish.ps1 -Tag $TAG
     uploads gas-$VERSION-windows-x64.exe and its .sha256 to the draft.
  2. On this Mac: scripts/mac/finish-release.sh --dry-run $VERSION, then scripts/mac/finish-release.sh $VERSION
     checks the 5 files, publishes the release as the latest, and updates the Homebrew tap.
EOF
