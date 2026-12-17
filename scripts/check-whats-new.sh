#!/bin/bash
# Fails when <from-ref>..<to-ref> has new features but the same What's new revision.
set -euo pipefail
cd "$(dirname "$0")/.."

[ $# -eq 2 ] || { echo "usage: scripts/check-whats-new.sh <from-ref> <to-ref>" >&2; exit 1; }

FEATURES=$(git log --reverse --format=%s "$1..$2" | { grep -E '^feat(\([^)]*\))?!?: ' || true; })
[ -n "$FEATURES" ] || exit 0

revision() {
  { git show "$1:Mac/App/WhatsNew.swift" 2>/dev/null || git show "$1:App/WhatsNew.swift" 2>/dev/null || true; } | sed -n 's/.*static let revision = \([0-9][0-9]*\).*/\1/p' | head -1
}
OLD=$(revision "$1")
NEW=$(revision "$2")
[ -n "$NEW" ] || { echo "check-whats-new.sh: no revision found in Mac/App/WhatsNew.swift at $2" >&2; exit 1; }
[ "$NEW" -le "${OLD:-0}" ] || exit 0

echo "What's new is still at revision $NEW, but these features are new:" >&2
printf '%s\n' "$FEATURES" | sed 's/^/  /' >&2
exit 1
