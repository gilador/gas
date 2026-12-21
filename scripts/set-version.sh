#!/bin/bash
set -euo pipefail

fail() { echo "set-version.sh: $*" >&2; exit 1; }

[ $# -eq 2 ] || fail "usage: set-version.sh <version> <build>"
VERSION="$1"
BUILD="$2"
echo "$VERSION" | grep -Eq '^[0-9]+(\.[0-9]+){1,3}$' || fail "version must look like 1.0.42, got '$VERSION'"
echo "$BUILD" | grep -Eq '^[1-9][0-9]*$' || fail "build must be a positive integer, got '$BUILD'"

cd "${GAS_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
[ -f project.yml ] || fail "project.yml not found"

TMP=$(mktemp "${TMPDIR:-/tmp}/set-version.XXXXXX")
trap 'rm -f "$TMP"' EXIT
sed -e "s/^\([[:space:]]*MARKETING_VERSION:\).*/\1 \"$VERSION\"/" -e "s/^\([[:space:]]*CURRENT_PROJECT_VERSION:\).*/\1 \"$BUILD\"/" project.yml > "$TMP"

MARKS=$(grep -c '^[[:space:]]*MARKETING_VERSION:' "$TMP" || true)
BUILDS=$(grep -c '^[[:space:]]*CURRENT_PROJECT_VERSION:' "$TMP" || true)
[ "$MARKS" -gt 0 ] && [ "$BUILDS" -gt 0 ] || fail "project.yml has no version lines"
[ "$(grep '^[[:space:]]*MARKETING_VERSION:' "$TMP" | grep -vc "\"$VERSION\"" || true)" = 0 ] || fail "a MARKETING_VERSION line did not take the new value"
[ "$(grep '^[[:space:]]*CURRENT_PROJECT_VERSION:' "$TMP" | grep -vc "\"$BUILD\"" || true)" = 0 ] || fail "a CURRENT_PROJECT_VERSION line did not take the new value"

cat "$TMP" > project.yml
