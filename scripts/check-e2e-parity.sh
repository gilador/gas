#!/bin/bash
# Fails when docs/e2e-journeys.md and the two end-to-end suites disagree.
set -euo pipefail
cd "${1:-$(cd "$(dirname "$0")/.." && pwd)}"

LIST=docs/e2e-journeys.md
MAC=Mac/E2E
WIN=Windows/Gas.E2E

fail() { echo "check-e2e-parity.sh: $*" >&2; exit 1; }

[ -f "$LIST" ] || fail "$LIST is missing"

ROWS=$({ grep -E '^\| J[0-9]+ \|' "$LIST" || true; } | tr -d '\r')
[ -n "$ROWS" ] || fail "no journeys in $LIST"

tests_in() {
  local dir=$1 files=$2 pattern=$3
  [ -d "$dir" ] || return 0
  { grep -rhv --include="$files" '^[[:space:]]*//' "$dir" || true; } |
    { grep -oE "$pattern" || true; } |
    { grep -oE 'J[0-9]+_' || true; } |
    tr -d '_' | sort -u
}

MAC_IDS=$(tests_in "$MAC" '*.swift' 'func[[:space:]]+testJ[0-9]+_')
WIN_IDS=$(tests_in "$WIN" '*.cs' '(void|Task)[[:space:]]+J[0-9]+_')
LISTED=$(printf '%s\n' "$ROWS" | awk '{ print $2 }')

PROBLEMS=0
problem() { echo "$*" >&2; PROBLEMS=1; }

has() { printf '%s\n' "$1" | grep -qx "$2"; }

for ID in $(printf '%s\n' "$LISTED" | sort | uniq -d); do
  problem "$ID is in $LIST twice"
done

while IFS='|' read -r _ ID _ APPS _; do
  ID=$(echo $ID)
  APPS=$(printf '%s' "$APPS" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  NEEDS_MAC=1
  NEEDS_WIN=1
  case "$APPS" in
    Both) ;;
    "Mac only: "?*) NEEDS_WIN=0 ;;
    "Windows only: "?*) NEEDS_MAC=0 ;;
    *)
      problem "$ID: the Apps column must be Both, 'Mac only: <reason>' or 'Windows only: <reason>'"
      continue
      ;;
  esac
  [ $NEEDS_MAC -eq 0 ] || has "$MAC_IDS" "$ID" || problem "$ID has no Mac test under $MAC"
  [ $NEEDS_WIN -eq 0 ] || has "$WIN_IDS" "$ID" || problem "$ID has no Windows test under $WIN"
done <<< "$(printf '%s\n' "$ROWS" | awk '!seen[$2]++')"

for ID in $MAC_IDS; do
  has "$LISTED" "$ID" || problem "$ID has a Mac test but is not in $LIST"
done
for ID in $WIN_IDS; do
  has "$LISTED" "$ID" || problem "$ID has a Windows test but is not in $LIST"
done

exit $PROBLEMS
