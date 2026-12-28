#!/bin/bash
# Runs every check before a release and writes <out>/plan.env and <out>/notes.md.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
export GAS_ROOT="${GAS_ROOT:-$(cd "$HERE/.." && pwd)}"
cd "$GAS_ROOT"

fail() { echo "release-plan.sh: $*" >&2; exit 1; }

MODE="" OUT="" COMMIT="" VERSION="" NOTES_SINCE="" NO_WHATS_NEW="" ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --mode|--out|--commit|--version|--notes-since|--no-whats-new|--only)
      [ $# -ge 2 ] || fail "$1 needs a value"
      case "$1" in
        --mode) MODE=$2 ;;
        --out) OUT=$2 ;;
        --commit) COMMIT=$2 ;;
        --version) VERSION=$2 ;;
        --notes-since) NOTES_SINCE=$2 ;;
        --no-whats-new) NO_WHATS_NEW=$2 ;;
        --only) ONLY=$2 ;;
      esac
      shift 2 ;;
    *) fail "unknown option '$1'" ;;
  esac
done

case "$MODE" in dry-run|release) ;; *) fail "--mode must be dry-run or release" ;; esac
[ -n "$OUT" ] || fail "--out needs a folder"
case "$NO_WHATS_NEW" in ""|mac|windows|both) ;; *) fail "--no-whats-new needs mac, windows or both" ;; esac
case "$ONLY" in ""|mac|windows) ;; *) fail "--only needs mac or windows" ;; esac
GAS_REPO="${GAS_REPO:-gilador/gas}"
printf '%s\n' "$GAS_REPO" | grep -Eq '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' || fail "GAS_REPO is not owner/name"
ACTOR="${GITHUB_ACTOR:-}"
TRIGGERER="${GITHUB_TRIGGERING_ACTOR:-$ACTOR}"
printf '%s\n' "$ACTOR" | grep -Eq '^[A-Za-z0-9-]+$' || fail "GITHUB_ACTOR is missing or not a user name"
printf '%s\n' "$TRIGGERER" | grep -Eq '^[A-Za-z0-9-]+$' || fail "GITHUB_TRIGGERING_ACTOR is not a user name"
if [ -n "$COMMIT" ]; then
  printf '%s\n' "$COMMIT" | grep -Eq '^[0-9a-f]{7,40}$' || fail "--commit must be a commit hash"
fi
[ "$MODE" = dry-run ] || [ -n "$COMMIT" ] || fail "release mode needs --commit"

git fetch -q --tags origin

DONE=" "
for WHO in "$ACTOR" "$TRIGGERER"; do
  case "$DONE" in *" $WHO "*) continue ;; esac
  DONE="$DONE$WHO "
  PERMISSION=$(gh api "repos/$GAS_REPO/collaborators/$WHO/permission" --jq .permission) || fail "cannot read the permission of $WHO"
  [ "$PERMISSION" = admin ] || fail "$WHO is not an admin of $GAS_REPO, only admins release"
done

MAIN=$(git rev-parse --verify -q "origin/main^{commit}") || fail "origin/main not found"
DEV=$(git rev-parse --verify -q "origin/dev^{commit}") || fail "origin/dev not found"
if [ -n "$COMMIT" ]; then
  FULL=$(git rev-parse --verify -q "$COMMIT^{commit}") || fail "commit $COMMIT not found"
  [ "$FULL" = "$DEV" ] || fail "dev has moved: $COMMIT is not the tip of origin/dev (${DEV:0:7}), start again from dev"
fi
git merge-base --is-ancestor "$MAIN" "$DEV" || fail "main has commits that dev lacks, run scripts/sync-dev.sh first"
SHA=$DEV

LATEST_TAG=""
if ! ANSWER=$(gh api "repos/$GAS_REPO/releases/latest" --jq .tag_name 2>&1); then
  case "$ANSWER" in
    *"HTTP 404"*) ;;
    *) fail "cannot read the latest release, try again" ;;
  esac
else
  LATEST_TAG=$ANSWER
fi
if [ -n "$LATEST_TAG" ]; then
  printf '%s\n' "$LATEST_TAG" | grep -Eq '^v[0-9]+(\.[0-9]+){1,3}$' || fail "latest release tag '$LATEST_TAG' is not a version"
  LATEST_SHA=$(git rev-parse --verify -q "refs/tags/$LATEST_TAG^{commit}") || fail "tag $LATEST_TAG of the latest release is not on origin"
  NEW_COMMITS=$(git rev-list --count "$LATEST_SHA..$SHA")
  [ "$NEW_COMMITS" -gt 0 ] || fail "no new commit after $LATEST_TAG, there is nothing to release"
  FROM=$LATEST_SHA
else
  NEW_COMMITS=$(git rev-list --count "$SHA")
  FROM=$(git rev-list --max-parents=0 "$SHA" | tail -1)
fi

if [ -n "$NOTES_SINCE" ]; then
  SINCE=$(git rev-parse --verify -q "$NOTES_SINCE^{commit}") || fail "--notes-since $NOTES_SINCE is not a tag or commit"
else
  SINCE=$FROM
fi

SKIP_ARGS=()
[ -z "$NO_WHATS_NEW" ] || SKIP_ARGS=(--skip "$NO_WHATS_NEW")
"$HERE/check-whats-new.sh" ${SKIP_ARGS[@]+"${SKIP_ARGS[@]}"} "$FROM" "$SHA" || fail "What's new is behind, raise the revision or pass --no-whats-new with the owner's OK"

RUNS=$(gh api --paginate "repos/$GAS_REPO/commits/$SHA/check-runs" --jq '.check_runs[] | [.name, .conclusion] | @tsv') || fail "cannot read the checks of ${SHA:0:7}"
REQUIRED="ci-scripts"
case "$ONLY" in
  mac) REQUIRED="$REQUIRED ci-mac" ;;
  windows) REQUIRED="$REQUIRED ci-windows e2e-windows" ;;
  *) REQUIRED="$REQUIRED ci-mac ci-windows e2e-windows" ;;
esac
for NAME in $REQUIRED; do
  CONCLUSION=$(printf '%s\n' "$RUNS" | awk -F'\t' -v n="$NAME" '$1 == n {print $2; exit}')
  [ -n "$CONCLUSION" ] || fail "check $NAME has not run on ${SHA:0:7}: wait for it, or start the ci or e2e workflow on dev"
  [ "$CONCLUSION" = success ] || fail "check $NAME is $CONCLUSION on ${SHA:0:7}, fix it first"
done

NEXT_ARGS=()
[ -z "$VERSION" ] || NEXT_ARGS=("$VERSION")
NEXT=$("$HERE/next-version.sh" ${NEXT_ARGS[@]+"${NEXT_ARGS[@]}"}) || exit 1
V=$(printf '%s\n' "$NEXT" | sed -n 's/^version=//p')
B=$(printf '%s\n' "$NEXT" | sed -n 's/^build=//p')

LS_RC=0
git ls-remote --exit-code --tags origin "refs/tags/v$V" >/dev/null 2>&1 || LS_RC=$?
case "$LS_RC" in
  2) ;;
  0) fail "tag v$V already exists on origin, pick another version" ;;
  *) fail "cannot read the tags on origin, try again" ;;
esac
if ANSWER=$(gh api "repos/$GAS_REPO/releases/tags/v$V" --jq .tag_name 2>&1); then
  fail "a release for v$V already exists, pick another version"
fi
case "$ANSWER" in
  *"HTTP 404"*) ;;
  *) fail "cannot check for a release of v$V, try again" ;;
esac

PAGES=$(gh api --paginate "repos/$GAS_REPO/releases" --jq '[.[] | select(.draft)] | length') || fail "cannot list the releases"
DRAFTS=$(printf '%s\n' "$PAGES" | awk '{n += $1} END {print n + 0}')
[ "$DRAFTS" = 0 ] || fail "a draft release is waiting, finish or delete it first"

mkdir -p "$OUT"
"$HERE/release-notes.sh" "$SINCE" "$SHA" > "$OUT/notes.md"
{
  echo "version=$V"
  echo "build=$B"
  echo "commit=$SHA"
  echo "latest_tag=$LATEST_TAG"
  echo "only=$ONLY"
} > "$OUT/plan.env"

echo "Version:     $V (build $B)"
echo "Commit:      ${SHA:0:7}"
echo "Latest tag:  ${LATEST_TAG:-none}"
echo "New commits: $NEW_COMMITS"
[ -z "$ONLY" ] || echo "Only:        $ONLY"
