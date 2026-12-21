#!/bin/bash
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
FILTER="${1:-}"
PASS=0
FAILED=0

for FILE in "$HERE"/test-*.sh; do
  [ -f "$FILE" ] || continue
  if ! LISTING=$(bash -c 'source "$1" && declare -F' _ "$FILE" 2>&1); then
    echo "FAIL $(basename "$FILE" .sh): cannot be loaded"
    printf '%s\n' "$LISTING"
    FAILED=$((FAILED + 1))
    continue
  fi
  FUNCS=$(printf '%s\n' "$LISTING" | awk '{print $3}' | grep '^test_' || true)
  for FN in $FUNCS; do
    NAME="$(basename "$FILE" .sh)/$FN"
    case "$NAME" in *"$FILTER"*) ;; *) continue ;; esac
    TMP=$(mktemp -d "${TMPDIR:-/tmp}/gas-test.XXXXXX")
    OUT=$(
      (
      export TEST_TMP="$TMP"
      export GH_LOG="$TMP/gh.log"
      export PATH="$HERE/stubs:$PATH"
      : > "$GH_LOG"
      source "$HERE/lib.sh"
      source "$FILE"
      set -e
      "$FN"
      ) 2>&1
    )
    RC=$?
    rm -rf "$TMP"
    if [ $RC -eq 0 ]; then
      echo "ok $NAME"
      PASS=$((PASS + 1))
    else
      echo "FAIL $NAME"
      [ -z "$OUT" ] || printf '%s\n' "$OUT"
      FAILED=$((FAILED + 1))
    fi
  done
done

echo "$PASS passed, $FAILED failed"
[ $((PASS + FAILED)) -gt 0 ] && [ $FAILED -eq 0 ]
