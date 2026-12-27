#!/bin/bash

CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/check-e2e-parity.sh"

new_tree() {
  TREE=$(mktemp -d "$TEST_TMP/tree.XXXXXX")
  mkdir -p "$TREE/docs" "$TREE/Mac/E2E" "$TREE/Windows/Gas.E2E"
  printf '| Id | Journey | Apps | Ids |\n| --- | --- | --- | --- |\n' > "$TREE/docs/e2e-journeys.md"
}

journey() {
  printf '| %s | A journey | %s | `popup` |\n' "$1" "$2" >> "$TREE/docs/e2e-journeys.md"
}

mac_test() {
  printf 'final class T: XCTestCase {\n    func test%s_Something() throws {}\n}\n' "$1" > "$TREE/Mac/E2E/$1.swift"
}

windows_test() {
  printf 'public class T\n{\n    [Fact]\n    public void %s_Something() { }\n}\n' "$1" > "$TREE/Windows/Gas.E2E/$1.cs"
}

test_passes_when_both_apps_have_every_journey() {
  new_tree
  journey J01 Both
  journey J02 Both
  mac_test J01
  mac_test J02
  windows_test J01
  windows_test J02
  local out
  out=$("$CHECK" "$TREE" 2>&1)
  assert_eq "$out" ""
}

test_fails_when_windows_misses_a_journey() {
  new_tree
  journey J01 Both
  journey J02 Both
  mac_test J01
  mac_test J02
  windows_test J01
  assert_fails "$CHECK" "$TREE"
  assert_eq "$LAST_ERR" "J02 has no Windows test under Windows/Gas.E2E"
}

test_fails_when_the_mac_misses_a_journey() {
  new_tree
  journey J01 Both
  windows_test J01
  rmdir "$TREE/Mac/E2E"
  assert_fails "$CHECK" "$TREE"
  assert_eq "$LAST_ERR" "J01 has no Mac test under Mac/E2E"
}

test_a_mac_only_journey_needs_no_windows_test() {
  new_tree
  journey J14 "Mac only: Windows sizes tray icons itself"
  journey J15 "Windows only: the Mac has no tray"
  mac_test J14
  windows_test J15
  "$CHECK" "$TREE"
}

test_fails_on_a_test_for_an_unknown_journey() {
  new_tree
  journey J01 Both
  mac_test J01
  windows_test J01
  mac_test J07
  windows_test J08
  assert_fails "$CHECK" "$TREE"
  assert_contains "$LAST_ERR" "J07 has a Mac test but is not in docs/e2e-journeys.md"
  assert_contains "$LAST_ERR" "J08 has a Windows test but is not in docs/e2e-journeys.md"
}

test_fails_on_a_journey_listed_twice() {
  new_tree
  journey J01 Both
  journey J01 Both
  mac_test J01
  windows_test J01
  assert_fails "$CHECK" "$TREE"
  assert_eq "$LAST_ERR" "J01 is in docs/e2e-journeys.md twice"
}

test_a_one_app_journey_without_a_reason_fails() {
  new_tree
  journey J01 "Mac only:"
  journey J02 "Windows only"
  mac_test J01
  windows_test J02
  assert_fails "$CHECK" "$TREE"
  assert_contains "$LAST_ERR" "J01: the Apps column"
  assert_contains "$LAST_ERR" "J02: the Apps column"
}

test_a_commented_out_test_does_not_count() {
  new_tree
  journey J01 Both
  mac_test J01
  printf '    // public void J01_Something() { }\n' > "$TREE/Windows/Gas.E2E/J01.cs"
  assert_fails "$CHECK" "$TREE"
  assert_eq "$LAST_ERR" "J01 has no Windows test under Windows/Gas.E2E"
}

test_an_async_windows_test_counts() {
  new_tree
  journey J01 "Windows only: the Mac has no tray"
  printf '    public async Task J01_Something() { }\r\n' > "$TREE/Windows/Gas.E2E/J01.cs"
  "$CHECK" "$TREE"
}

test_a_list_without_journeys_fails() {
  new_tree
  assert_fails "$CHECK" "$TREE"
  assert_contains "$LAST_ERR" "no journeys"
}
