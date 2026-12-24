#!/bin/bash
# Fails when <from-ref>..<to-ref> has new features but a What's new list kept its revision.
set -euo pipefail
cd "${GAS_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"

fail() { echo "check-whats-new.sh: $*" >&2; exit 1; }

SKIP=none
if [ "${1:-}" = "--skip" ]; then
  [ $# -ge 2 ] || fail "--skip needs mac, windows or both"
  case "$2" in
    mac|windows|both) SKIP=$2 ;;
    *) fail "--skip needs mac, windows or both" ;;
  esac
  shift 2
fi

[ $# -eq 2 ] || { echo "usage: scripts/check-whats-new.sh [--skip mac|windows|both] <from-ref> <to-ref>" >&2; exit 1; }

FEATURES=$(git log --reverse --format=%s "$1..$2" | { grep -E '^feat(\([^)]*\))?!?: ' || true; })
[ -n "$FEATURES" ] || exit 0

MAC=Mac/App/WhatsNew.swift
WIN=Sources/UsageEngine/WhatsNew.swift

read_revision() {
  sed -n 's/.*static let revision = \([^ ]*\).*/\1/p' | head -1
}

mac_revision() {
  { git show "$1:$MAC" 2>/dev/null || git show "$1:App/WhatsNew.swift" 2>/dev/null || true; } | read_revision
}

win_revision() {
  { git show "$1:$WIN" 2>/dev/null || true; } | read_revision
}

BEHIND=""

check() {
  local reader=$1 path=$2 old new
  old=$("$reader" "$FROM")
  new=$("$reader" "$TO")
  [ -n "$new" ] || fail "no revision found in $path at $TO"
  case "$new" in *[!0-9]*) fail "the revision in $path at $TO is not a number" ;; esac
  case "$old" in *[!0-9]*) fail "the revision in $path at $FROM is not a number" ;; esac
  if [ "$new" -le "${old:-0}" ]; then
    BEHIND="$BEHIND $path"
    echo "$path is still at revision $new" >&2
  fi
}

FROM=$1
TO=$2

[ "$SKIP" = mac ] || [ "$SKIP" = both ] || check mac_revision "$MAC"
[ "$SKIP" = windows ] || [ "$SKIP" = both ] || check win_revision "$WIN"

[ -n "$BEHIND" ] || exit 0

echo "What's new needs a higher revision, because these features are new:" >&2
printf '%s\n' "$FEATURES" | sed 's/^/  /' >&2
exit 1
