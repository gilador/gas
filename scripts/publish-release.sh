#!/bin/bash
# Moves main to the tested dev commit plus the version bump, publishes the draft release and updates Homebrew.
set -euo pipefail

ORIG_PWD="$PWD"
HERE="$(cd "$(dirname "$0")" && pwd)"
export GAS_ROOT="${GAS_ROOT:-$(cd "$HERE/.." && pwd)}"
cd "$GAS_ROOT"

fail() { echo "publish-release.sh: $*" >&2; exit 1; }

ONLY="" SUMS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --only)
      [ $# -ge 2 ] || fail "--only needs a value"
      ONLY=$2
      shift 2 ;;
    --expect-sums)
      [ $# -ge 2 ] || fail "--expect-sums needs a file"
      SUMS=$2
      shift 2 ;;
    -*) fail "unknown option '$1'" ;;
    *) break ;;
  esac
done
[ $# -eq 3 ] || fail "usage: publish-release.sh [--only mac|windows] [--expect-sums <file>] <version> <build> <commit>"
VERSION=$1
BUILD=$2
COMMIT=$3

case "$ONLY" in ""|mac|windows) ;; *) fail "--only needs mac or windows" ;; esac
RE_VERSION='^[0-9]+\.[0-9]+\.[0-9]+$'
RE_BUILD='^[0-9]+$'
RE_COMMIT='^[0-9a-f]{40}$'
RE_REPO='^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'
[[ $VERSION =~ $RE_VERSION ]] || fail "version must look like 1.0.42"
[[ $BUILD =~ $RE_BUILD ]] || fail "build must be a number"
[[ $COMMIT =~ $RE_COMMIT ]] || fail "commit must be a full 40 character hash"
GAS_REPO="${GAS_REPO:-gilador/gas}"
[[ $GAS_REPO =~ $RE_REPO ]] || fail "GAS_REPO is not owner/name"
[ -n "${GAS_BUMP_NAME:-}" ] || fail "GAS_BUMP_NAME is not set"
[ -n "${GAS_BUMP_EMAIL:-}" ] || fail "GAS_BUMP_EMAIL is not set"

TAG="v$VERSION"
case "$ONLY" in
  "") EXPECTED="gas-$VERSION.dmg gas-$VERSION.pkg gas-$VERSION.pkg.sha256 gas-$VERSION-windows-x64.exe gas-$VERSION-windows-x64.exe.sha256" ;;
  mac) EXPECTED="gas-$VERSION.dmg gas-$VERSION.pkg gas-$VERSION.pkg.sha256" ;;
  windows) EXPECTED="gas-$VERSION-windows-x64.exe gas-$VERSION-windows-x64.exe.sha256" ;;
esac
EXPECTED_SORTED=$(printf '%s\n' $EXPECTED | LC_ALL=C sort)

TMPS=$(mktemp -d "${TMPDIR:-/tmp}/publish-release.XXXXXX")
WT="$TMPS/bump"
cleanup() {
  git -C "$GAS_ROOT" worktree remove --force "$WT" >/dev/null 2>&1 || true
  git -C "$GAS_ROOT" worktree prune >/dev/null 2>&1 || true
  rm -rf "$TMPS"
}
trap cleanup EXIT

git fetch -q origin +refs/heads/main:refs/remotes/origin/main --tags || fail "cannot fetch origin"
MAIN=$(git rev-parse --verify -q "refs/remotes/origin/main^{commit}") || fail "origin/main not found"
git rev-parse --verify -q "$COMMIT^{commit}" >/dev/null || fail "commit ${COMMIT:0:7} is not in this checkout"

RC=0
VIEW=$(gh release view "$TAG" --repo "$GAS_REPO" --json isDraft,tagName --jq '"\(.isDraft) \(.tagName)"' 2>&1) || RC=$?
if [ "$RC" -ne 0 ]; then
  case "$VIEW" in
    *"release not found"*) fail "no draft for $TAG" ;;
    *) fail "cannot read the release $TAG, try again" ;;
  esac
fi
IS_DRAFT=${VIEW%% *}
VIEW_TAG=${VIEW#* }
[ "$VIEW_TAG" = "$TAG" ] || fail "the release answered with tag '$VIEW_TAG', not $TAG"
case "$IS_DRAFT" in true|false) ;; *) fail "cannot tell if $TAG is a draft" ;; esac

mkdir "$TMPS/assets"
gh release download "$TAG" --repo "$GAS_REPO" --dir "$TMPS/assets" >/dev/null || fail "cannot download the files of $TAG"
ONLY_ARGS=()
[ -z "$ONLY" ] || ONLY_ARGS=(--only "$ONLY")
"$HERE/check-release-files.sh" ${ONLY_ARGS[@]+"${ONLY_ARGS[@]}"} "$TMPS/assets" "$VERSION" || fail "the files of $TAG are wrong"

if [ -n "$SUMS" ]; then
  case "$SUMS" in /*) ;; *) SUMS="$ORIG_PWD/$SUMS" ;; esac
  [ -f "$SUMS" ] || fail "$SUMS is not a file"
  RE_SUM_LINE='^[0-9a-f]{64}  [A-Za-z0-9._-]+$'
  [ -s "$SUMS" ] || fail "the sums file is empty"
  while IFS= read -r LINE || [ -n "$LINE" ]; do
    [[ $LINE =~ $RE_SUM_LINE ]] || fail "the sums file has a line that is not '<sha256>  <name>'"
  done < "$SUMS"
  HAVE=$(cd "$TMPS/assets" && for F in *; do
    if command -v shasum >/dev/null 2>&1; then H=$(shasum -a 256 "$F" | cut -d' ' -f1); else H=$(sha256sum "$F" | cut -d' ' -f1); fi
    printf '%s  %s\n' "$H" "$F"
  done | LC_ALL=C sort)
  WANT=$(LC_ALL=C sort "$SUMS")
  [ "$HAVE" = "$WANT" ] || fail "the files of $TAG are not the files that were built"
fi

git worktree add -q --detach "$WT" "$COMMIT" || fail "cannot check out ${COMMIT:0:7}"
GAS_ROOT="$WT" "$HERE/set-version.sh" "$VERSION" "$BUILD" || fail "cannot set the version"
git -C "$WT" add -A
WANT_TREE=$(git -C "$WT" write-tree)
[ "$WANT_TREE" != "$(git rev-parse "$COMMIT^{tree}")" ] || fail "the version bump changes nothing, is $VERSION already in ${COMMIT:0:7}?"

MOVED="main moved while the release waited; delete the draft with the owner's OK and release again"

is_bump() {
  [ "$(git rev-list --parents -n 1 "$1")" = "$1 $COMMIT" ] \
    && [ "$(git log -1 --format=%s "$1")" = "release: gas $VERSION" ] \
    && [ "$(git rev-parse "$1^{tree}")" = "$WANT_TREE" ]
}

remote_tag_sha() {
  local out rc=0 sha
  out=$(git ls-remote origin "refs/tags/$TAG" "refs/tags/$TAG^{}") || rc=$?
  [ "$rc" -eq 0 ] || return 1
  sha=$(printf '%s\n' "$out" | awk '/\^\{\}$/ {print $1}' | head -1)
  [ -n "$sha" ] || sha=$(printf '%s\n' "$out" | awk 'NF {print $1; exit}')
  printf '%s' "$sha"
}

TAG_SHA=$(remote_tag_sha) || fail "cannot read the tags on origin, try again"

if [ "$IS_DRAFT" = true ]; then
  CAND=$(git rev-list --first-parent --reverse "$COMMIT..$MAIN" | sed -n 1p)
  if [ -n "$CAND" ]; then
    is_bump "$CAND" || fail "$MOVED"
    [ -z "$TAG_SHA" ] || [ "$TAG_SHA" = "$CAND" ] || fail "tag $TAG already exists on origin at ${TAG_SHA:0:7}, not on the bump"
    BUMP=$CAND
  else
    git merge-base --is-ancestor "$MAIN" "$COMMIT" || fail "$MOVED"
    [ -z "$TAG_SHA" ] || fail "tag $TAG already exists on origin at ${TAG_SHA:0:7}, not on a bump"
    BUMP=""
  fi
else
  ! git merge-base --is-ancestor "$MAIN" "$COMMIT" || fail "$TAG is published but the bump is not on main, ask the owner"
  [ -n "$TAG_SHA" ] || fail "$TAG is published but has no tag on origin"
  is_bump "$TAG_SHA" || fail "$TAG is published at ${TAG_SHA:0:7}, not on the bump"
  BUMP=$TAG_SHA
fi

if [ -z "$BUMP" ]; then
  git -C "$WT" -c "user.name=$GAS_BUMP_NAME" -c "user.email=$GAS_BUMP_EMAIL" -c commit.gpgsign=false commit -q --no-verify -m "release: gas $VERSION" || fail "cannot commit the version bump"
  BUMP=$(git -C "$WT" rev-parse HEAD)
  RC=0
  PUSH_ERR=$(git push -q origin "$BUMP:refs/heads/main" 2>&1) || RC=$?
  if [ "$RC" -ne 0 ]; then
    NOW=""
    if git fetch -q origin +refs/heads/main:refs/remotes/origin/main 2>/dev/null; then
      NOW=$(git rev-parse --verify -q "refs/remotes/origin/main^{commit}" || true)
    fi
    if [ "$NOW" = "$BUMP" ]; then
      :
    elif [ -n "$NOW" ] && [ "$NOW" != "$MAIN" ]; then
      fail "$MOVED"
    else
      FIRST=$(printf '%s\n' "$PUSH_ERR" | head -1 | sed 's|://[^/@ ]*@|://|g')
      fail "push failed, try again: $FIRST"
    fi
  fi
fi

if [ "$IS_DRAFT" = true ]; then
  LATEST_FLAG=--latest
  [ "$ONLY" != windows ] || LATEST_FLAG=--latest=false
  gh release edit "$TAG" --repo "$GAS_REPO" --target "$BUMP" --draft=false "$LATEST_FLAG" >/dev/null || fail "cannot publish $TAG"
  GOT_TAG=""
  for TRY in 1 2 3 4 5; do
    GOT_TAG=$(remote_tag_sha || true)
    [ "$GOT_TAG" != "$BUMP" ] || break
    [ "$TRY" -eq 5 ] || sleep "${GAS_TAG_WAIT:-3}"
  done
  [ "$GOT_TAG" = "$BUMP" ] || fail "$TAG is published but its tag on origin is not on the bump ${BUMP:0:7}, check the tag on GitHub and ask the owner (delete nothing)"
fi

RC=0
LATEST=$(gh api "repos/$GAS_REPO/releases/latest" --jq '.tag_name, .immutable, (.assets[].name)' 2>&1) || RC=$?
if [ "$ONLY" = windows ]; then
  if [ "$RC" -ne 0 ]; then
    case "$LATEST" in
      *"HTTP 404"*) LATEST="" ;;
      *) fail "cannot read the latest release, try again" ;;
    esac
  fi
  [ "$(printf '%s\n' "$LATEST" | head -1)" != "$TAG" ] || fail "$TAG is the latest release, but a Windows-only release must not be"
else
  [ "$RC" -eq 0 ] || fail "cannot read the latest release, try again"
  [ "$(printf '%s\n' "$LATEST" | sed -n 1p)" = "$TAG" ] || fail "the latest release is not $TAG"
  [ "$(printf '%s\n' "$LATEST" | sed -n 2p)" = true ] || fail "$TAG is not immutable"
  GOT=$(printf '%s\n' "$LATEST" | sed -n '3,$p' | LC_ALL=C sort)
  [ "$GOT" = "$EXPECTED_SORTED" ] || fail "the files of the latest release are not the expected set"
fi

if [ "$ONLY" != windows ]; then
  mkdir -p "$GAS_ROOT/dist"
  gh release download "$TAG" --repo "$GAS_REPO" -p "gas-$VERSION.dmg" -D "$GAS_ROOT/dist" --clobber >/dev/null || fail "cannot download gas-$VERSION.dmg"
  "$HERE/mac/update-tap.sh" "$VERSION" || fail "cannot update Homebrew"
  if command -v shasum >/dev/null 2>&1; then
    DMG_SHA=$(shasum -a 256 "$GAS_ROOT/dist/gas-$VERSION.dmg" | cut -d' ' -f1)
  else
    DMG_SHA=$(sha256sum "$GAS_ROOT/dist/gas-$VERSION.dmg" | cut -d' ' -f1)
  fi
  CASK=$(gh api "repos/${GAS_TAP:-gilador/homebrew-tap}/contents/Casks/gas.rb" --jq .content | base64 --decode) || fail "cannot read the cask back"
  printf '%s\n' "$CASK" | grep -q "^  version \"$VERSION\"" || fail "the cask does not show version $VERSION"
  printf '%s\n' "$CASK" | grep -q "^  sha256 \"$DMG_SHA\"" || fail "the cask does not show the sha256 of gas-$VERSION.dmg"
fi

URL=$(gh release view "$TAG" --repo "$GAS_REPO" --json url --jq .url) || fail "cannot read the release address"
echo "Tag:     $TAG"
echo "Bump:    ${BUMP:0:7}"
echo "Release: $URL"
