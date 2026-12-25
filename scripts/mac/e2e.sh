#!/bin/bash
# Clicks through the Mac journeys in docs/e2e-journeys.md, all of them or those a filter such as J02 names.
set -euo pipefail
cd "$(dirname "$0")/../.."

fail() { echo "e2e.sh: $1" >&2; exit 1; }

[ $# -le 1 ] || fail "usage: scripts/mac/e2e.sh [filter]"
FILTER="${1:-}"
OUT=build/e2e
RESULT="$OUT/mac.xcresult"
LOG="$OUT/mac.log"

command -v xcodegen >/dev/null 2>&1 || fail "xcodegen not found on PATH. Install it: brew install xcodegen"
# On a locked screen no window of gas shows, and every test fails at its first wait.
if ioreg -n Root -d1 | grep -q '"IOConsoleLocked" = Yes'; then
  fail "the screen is locked. Unlock it and leave the mouse and keyboard alone while the tests run"
fi

ONLY=()
if [ -n "$FILTER" ]; then
  while IFS= read -r TEST; do
    [ -z "$TEST" ] || ONLY+=("-only-testing:AgentUsageE2E/$TEST")
  done <<< "$(awk -v filter="$FILTER" '
    match($0, /class [A-Za-z0-9_]+/) { class = substr($0, RSTART + 6, RLENGTH - 6) }
    match($0, /func test[A-Za-z0-9_]+/) {
      test = substr($0, RSTART + 5, RLENGTH - 5)
      if (index(test, filter)) print class "/" test
    }' Mac/E2E/*.swift)"
  [ ${#ONLY[@]} -gt 0 ] || fail "no test matches '$FILTER'"
fi

mkdir -p "$OUT"
rm -rf "$RESULT"
xcodegen generate >/dev/null

STATUS=0
xcodebuild -project AgentUsage.xcodeproj -scheme AgentUsageE2E -destination 'platform=macOS' \
  -derivedDataPath build -resultBundlePath "$RESULT" ${ONLY[@]+"${ONLY[@]}"} test 2>&1 | tee "$LOG" || STATUS=$?

if [ $STATUS -ne 0 ]; then
  if grep -Eqi 'automation mode|not authorized|accessibility permission|initialize for UI testing' "$LOG"; then
    echo "e2e.sh: macOS did not allow UI automation. Run it again and accept the prompt," >&2
    echo "  or allow Xcode and your terminal in System Settings > Privacy & Security > Accessibility." >&2
  fi
  fail "the run failed, see $LOG and $RESULT"
fi

SUMMARY=$(xcrun xcresulttool get test-results summary --path "$RESULT")
count() { plutil -extract "$1" raw -o - - <<< "$SUMMARY"; }
TOTAL=$(count totalTestCount)
PASSED=$(count passedTests)
[ "$TOTAL" -gt 0 ] && [ "$PASSED" = "$TOTAL" ] || fail "$PASSED of $TOTAL tests passed, see $RESULT"
echo "e2e.sh: $PASSED of $TOTAL tests passed"
