#!/bin/bash
# Releases the latest dev: version bump, tests, commit and push to main, tag, ad-hoc build and sign, draft GitHub release.
set -euo pipefail
cd "$(dirname "$0")/../.."

DRY_RUN=0
NO_WHATS_NEW=0
NOTES_SINCE=""
VERSION=""
USAGE="usage: scripts/mac/release.sh [--dry-run] [--no-whats-new] [--notes-since <tag>] [version]   (set GH_TOKEN to publish with another gh account)"
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --no-whats-new) NO_WHATS_NEW=1; shift ;;
    --notes-since) [ $# -ge 2 ] || { echo "$USAGE" >&2; exit 1; }; NOTES_SINCE="$2"; shift 2 ;;
    -h|--help) echo "$USAGE"; exit 0 ;;
    *) VERSION="$1"; shift ;;
  esac
done

fail() { echo "release.sh: $*" >&2; exit 1; }

# Same normalization as build-release.sh, so a key it would reject stops us before any git change.
POSTHOG_KEY="${GAS_POSTHOG_KEY:-$(cat "${GAS_POSTHOG_KEY_FILE:-scripts/posthog-key.local}" 2>/dev/null || true)}"
POSTHOG_KEY="$(printf '%s' "$POSTHOG_KEY" | tr -d '[:space:]')"
if [ -z "$POSTHOG_KEY" ]; then
  echo "PostHog key missing: set GAS_POSTHOG_KEY or scripts/posthog-key.local" >&2
  exit 1
fi
unset POSTHOG_KEY

REPO="${GAS_REPO:-gilador/gas}"
command -v gh >/dev/null 2>&1 || fail "gh not found. Install it: brew install gh"
PERMISSION=$(gh repo view "$REPO" --json viewerPermission --jq .viewerPermission 2>/dev/null || true)
[ "$PERMISSION" = "ADMIN" ] || fail "only repo admins release; the gh account has ${PERMISSION:-no} permission on $REPO. Set GH_TOKEN for an admin account."

[ -z "$(git status --porcelain)" ] || fail "the working tree has uncommitted or untracked files. Commit, stash or remove them first."
git fetch -q origin
git merge-base --is-ancestor origin/main origin/dev || fail "main has commits that dev lacks. Run scripts/sync-dev.sh first."
git checkout -q --detach origin/dev

git fetch -q --tags origin
LATEST_TAG=$(gh release view --repo "$REPO" --json tagName --jq .tagName 2>/dev/null || true)
SINCE="first release"
if [ -n "$LATEST_TAG" ]; then
  RELEASED=$(git rev-parse "$LATEST_TAG^{commit}" 2>/dev/null) || fail "the latest release tag $LATEST_TAG is not in this repo. Run: git fetch --tags"
  NEW_COMMITS=$(git rev-list --count "$RELEASED..HEAD")
  [ "$NEW_COMMITS" -gt 0 ] || fail "dev ($(git rev-parse --short HEAD)) has no commits after $LATEST_TAG ($(git rev-parse --short "$RELEASED")); nothing new to release"
  SINCE="$NEW_COMMITS commit(s) after $LATEST_TAG"
  if [ "$NO_WHATS_NEW" = 0 ]; then
    scripts/check-whats-new.sh "$RELEASED" HEAD || fail "update Mac/App/WhatsNew.swift (items and revision) in a pull request first. If no feature needs an entry, ask the owner, then add --no-whats-new."
  fi
fi

CURRENT=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml | head -1)
BUILD=$(sed -n 's/.*CURRENT_PROJECT_VERSION: "\(.*\)"/\1/p' project.yml | head -1)
BASE="$CURRENT"
BASE_BUILD="$BUILD"
# A release that is not the latest (say a Windows-only one) still uses up its version and build number.
HIGHEST_TAG=$(git tag -l 'v[0-9]*' --sort=-v:refname | head -1)
if [ -n "$HIGHEST_TAG" ] && [ "${HIGHEST_TAG#v}" != "$CURRENT" ] && [ "$(printf '%s\n%s\n' "${HIGHEST_TAG#v}" "$CURRENT" | sort -V | tail -1)" = "${HIGHEST_TAG#v}" ]; then
  BASE="${HIGHEST_TAG#v}"
  TAG_BUILD=$(git show "$HIGHEST_TAG:project.yml" 2>/dev/null | sed -n 's/.*CURRENT_PROJECT_VERSION: "\(.*\)"/\1/p' | head -1)
  [ -z "$TAG_BUILD" ] || [ "$TAG_BUILD" -le "$BASE_BUILD" ] || BASE_BUILD="$TAG_BUILD"
fi
[ -n "$VERSION" ] || VERSION="${BASE%.*}.$(( ${BASE##*.} + 1 ))"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || fail "version '$VERSION' must look like 1.0.26"
NEXT_BUILD=$((BASE_BUILD + 1))
if git ls-remote --exit-code --tags origin "refs/tags/v$VERSION" >/dev/null 2>&1; then
  fail "the tag v$VERSION already exists on origin. Pick another version. If its draft release waits for the Windows files, run scripts/mac/finish-release.sh $VERSION instead."
fi
if gh release view "v$VERSION" --repo "$REPO" --json tagName >/dev/null 2>&1; then
  fail "a release for v$VERSION already exists on $REPO (it may be a draft). Check it on GitHub before going on."
fi

NOTES_FROM="${LATEST_TAG:-$(git rev-list --max-parents=0 HEAD | tail -1)}"
if [ -n "$NOTES_SINCE" ]; then
  git rev-parse -q --verify "$NOTES_SINCE^{commit}" >/dev/null || fail "--notes-since $NOTES_SINCE is not a tag or commit in this repo. Run: git fetch --tags"
  NOTES_FROM="$NOTES_SINCE"
fi

echo "release.sh: dev $(git rev-parse --short HEAD) ($SINCE): $CURRENT ($BUILD) → $VERSION ($NEXT_BUILD), repo $REPO" >&2
[ "$BASE" = "$CURRENT" ] || echo "release.sh: counting on from $HIGHEST_TAG ($BASE_BUILD), the highest version tag" >&2
if [ "$DRY_RUN" = 1 ]; then
  echo "release.sh: release notes ($NOTES_FROM..dev):" >&2
  scripts/release-notes.sh "$NOTES_FROM" HEAD >&2
  echo "release.sh: dry run, nothing changed" >&2
  exit 0
fi

echo "→ Running tests…" >&2
TEST_LOG=$(mktemp)
swift test >"$TEST_LOG" 2>&1 || { tail -20 "$TEST_LOG" >&2; fail "tests failed (full log: $TEST_LOG)"; }
grep -E "Executed [0-9]+ tests" "$TEST_LOG" | tail -1 >&2

sed -i '' "s/MARKETING_VERSION: \"$CURRENT\"/MARKETING_VERSION: \"$VERSION\"/; s/CURRENT_PROJECT_VERSION: \"$BUILD\"/CURRENT_PROJECT_VERSION: \"$NEXT_BUILD\"/" project.yml
git add project.yml
git commit -q -m "release: gas $VERSION"
git push -q origin HEAD:refs/heads/main

# Public builds are always ad-hoc, so no developer name ends up in the signature.
GAS_OFFICIAL_RELEASE=1 SIGN_IDENTITY=- scripts/mac/package.sh all >&2
if [ -n "$NOTES_SINCE" ]; then
  PUBLISH=(scripts/mac/publish.sh --notes-since "$NOTES_SINCE" "$VERSION")
else
  PUBLISH=(scripts/mac/publish.sh "$VERSION")
fi
"${PUBLISH[@]}" || fail "the version bump is pushed, but the draft release was not made. Fix it, then run: ${PUBLISH[*]}"
scripts/sync-dev.sh >&2 || fail "the draft is made, but dev lacks the version bump. Run: scripts/sync-dev.sh"
