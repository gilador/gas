#!/bin/bash
# Brings the commits of main, such as the version bump of a release, back to dev.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
cd "${GAS_ROOT:-$HERE/..}"
REPO_DIR="$PWD"

fail() { echo "sync-dev.sh: $*" >&2; exit 1; }

IDENTITY=()
[ -z "${GAS_BUMP_NAME:-}" ] || IDENTITY+=(-c "user.name=$GAS_BUMP_NAME")
[ -z "${GAS_BUMP_EMAIL:-}" ] || IDENTITY+=(-c "user.email=$GAS_BUMP_EMAIL")

TMPS=$(mktemp -d "${TMPDIR:-/tmp}/sync-dev.XXXXXX")
WT="$TMPS/dev"
cleanup() {
  git -C "$REPO_DIR" worktree remove --force "$WT" >/dev/null 2>&1 || true
  git -C "$REPO_DIR" worktree prune >/dev/null 2>&1 || true
  rm -rf "$TMPS"
}
trap cleanup EXIT

for TRY in 1 2 3; do
  git fetch -q origin +refs/heads/main:refs/remotes/origin/main +refs/heads/dev:refs/remotes/origin/dev || fail "cannot fetch main and dev"
  MAIN=$(git rev-parse --verify -q "refs/remotes/origin/main^{commit}") || fail "origin/main not found"
  DEV=$(git rev-parse --verify -q "refs/remotes/origin/dev^{commit}") || fail "origin/dev not found"
  if git merge-base --is-ancestor "$MAIN" "$DEV"; then
    echo "dev has everything on main"
    exit 0
  fi
  if git merge-base --is-ancestor "$DEV" "$MAIN"; then
    NEXT=$MAIN
  else
    [ -d "$WT" ] || git worktree add -q --detach "$WT" "$DEV" || fail "cannot check out dev"
    git -C "$WT" checkout -q --detach "$DEV"
    git -C "$WT" ${IDENTITY[@]+"${IDENTITY[@]}"} -c commit.gpgsign=false merge -q --no-ff -m "chore: merge main into dev" "$MAIN" >/dev/null 2>&1 \
      || fail "main and dev conflict, merge main into dev by hand"
    NEXT=$(git -C "$WT" rev-parse HEAD)
  fi
  if git push -q origin "$NEXT:refs/heads/dev" 2>/dev/null; then
    echo "dev is at ${NEXT:0:7} and has everything on main"
    exit 0
  fi
done
fail "the push to dev was refused 3 times, run scripts/sync-dev.sh again"
