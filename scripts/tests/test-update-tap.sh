#!/bin/bash

TAP_SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/mac/update-tap.sh"
OLD_SHA=0000000000000000000000000000000000000000000000000000000000000000

setup() {
  export GAS_ROOT="$TEST_TMP/root"
  mkdir -p "$GAS_ROOT/dist"
  printf 'known dmg bytes' > "$GAS_ROOT/dist/gas-1.0.42.dmg"
  DMG_SHA=$(sha256_of "$GAS_ROOT/dist/gas-1.0.42.dmg")
  CASK_VERSION=${1:-1.0.39}
  CASK_SHA=${2:-$OLD_SHA}
  printf 'cask "gas" do\n  version "%s"\n  sha256 "%s"\n  url "https://example.com/gas-#{version}.dmg"\nend\n' "$CASK_VERSION" "$CASK_SHA" > "$TEST_TMP/cask.rb"
  cat > "$TEST_TMP/handler.sh" <<'H'
gh_handle() {
  case "$*" in
    *"-X PUT"*) echo fakecommit ;;
    *"--jq .sha") echo filesha123 ;;
    *"--jq .content") base64 < "$TEST_TMP/cask.rb" ;;
  esac
}
H
  export GH_HANDLER="$TEST_TMP/handler.sh"
}

test_dry_run_prints_the_new_lines_and_writes_nothing() {
  setup
  local out
  out=$("$TAP_SCRIPT" --dry-run 1.0.42 2>&1)
  assert_contains "$out" '  version "1.0.42"'
  assert_contains "$out" "  sha256 \"$DMG_SHA\""
  assert_contains "$out" "nothing was written"
  case "$(cat "$GH_LOG")" in *"-X PUT"*) assert_fail "dry run called PUT" ;; esac
}

test_sends_one_line_base64() {
  setup
  "$TAP_SCRIPT" 1.0.42 >/dev/null 2>&1
  local line content
  line=$(grep -e '-X PUT' "$GH_LOG")
  assert_eq "$(printf '%s\n' "$line" | wc -l | tr -d ' ')" "1"
  content=$(printf '%s\n' "$line" | sed -n 's/.* -f content=\([^ ]*\).*/\1/p')
  [ -n "$content" ] || assert_fail "no content in the PUT call"
  local decoded
  decoded=$(printf '%s' "$content" | base64 --decode)
  assert_contains "$decoded" '  version "1.0.42"'
  assert_contains "$decoded" "  sha256 \"$DMG_SHA\""
  assert_contains "$line" "-f sha=filesha123"
}

test_already_current_writes_nothing() {
  setup
  setup 1.0.42 "$DMG_SHA"
  "$TAP_SCRIPT" 1.0.42 >/dev/null 2>&1
  case "$(cat "$GH_LOG")" in *"-X PUT"*) assert_fail "wrote although current" ;; esac
}
