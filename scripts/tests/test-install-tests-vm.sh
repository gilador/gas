#!/bin/bash

VM_SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/mac/install-tests-vm.sh"

setup() {
  export TART_HOME_STUB="$TEST_TMP/machines" TART_LOG="$TEST_TMP/tart.log" TART_GUEST="$TEST_TMP/guest.sh"
  export GAS_INSTALL_OUT="$TEST_TMP/out"
  mkdir -p "$TART_HOME_STUB" "$TEST_TMP/files"
  : > "$TART_LOG"
  touch "$TART_HOME_STUB/gas-install-base"
  echo 'exit 0' > "$TART_GUEST"
  local name
  for name in gas-1.0.46.pkg gas-1.0.46.pkg.sha256 gas-1.0.46.dmg; do echo new > "$TEST_TMP/files/$name"; done
  cat > "$TEST_TMP/handler.sh" <<'H'
gh_handle() {
  case "$*" in
    *releases/latest*) echo v1.0.45 ;;
    "release download"*)
      while [ $# -gt 0 ]; do [ "$1" = -D ] && dir=$2; shift; done
      mkdir -p "$dir"; echo old > "$dir/gas-1.0.45.pkg"
      printf '%s  gas-1.0.45.pkg\n' "$(cd "$dir" && { sha256sum gas-1.0.45.pkg 2>/dev/null || shasum -a 256 gas-1.0.45.pkg; } | cut -d' ' -f1)" > "$dir/gas-1.0.45.pkg.sha256" ;;
  esac
}
H
  export GH_HANDLER="$TEST_TMP/handler.sh"
}

run_vm() { RC=0; OUT=$("$VM_SCRIPT" run --files "$TEST_TMP/files" --version 1.0.46 "$@" 2>&1) || RC=$?; }

test_every_journey_gets_its_own_clone() {
  setup
  run_vm
  assert_eq "$RC" 0
  assert_eq "$(grep '^ok ' <<<"$OUT" | tr '\n' ' ')" "ok I01 ok I01-dmg ok I02 ok I03 ok I04 "
  assert_eq "$(grep '^clone gas-install-base ' "$TART_LOG" | awk '{print $3}' | sort -u | wc -l | tr -d ' ')" 5
  assert_eq "$(ls "$TART_HOME_STUB")" gas-install-base
}

test_only_runs_the_named_journey() {
  setup
  run_vm --only I03
  assert_eq "$(grep '^ok ' <<<"$OUT")" "ok I03"
}

test_an_unknown_journey_is_refused() {
  setup
  run_vm --only I09
  assert_eq "$RC" 2
}

test_exits_1_when_a_journey_fails() {
  setup
  echo 'echo "the popup did not open" >&2; exit 1' > "$TART_GUEST"
  run_vm --only I01
  assert_eq "$RC" 1
  assert_contains "$OUT" "FAIL I01: the popup did not open"
}

test_the_clone_is_deleted_after_a_failure() {
  setup
  echo 'exit 1' > "$TART_GUEST"
  run_vm
  assert_eq "$(ls "$TART_HOME_STUB")" gas-install-base
}

test_the_base_machine_is_never_run_or_deleted() {
  setup
  run_vm
  assert_eq "$(grep -cE '^(run|exec|stop|delete) .*gas-install-base( |$)' "$TART_LOG" || true)" 0
}

test_the_machine_opens_no_window() {
  setup
  run_vm --only I01
  assert_contains "$(grep '^run ' "$TART_LOG")" "--no-graphics"
}

test_exits_3_when_tart_is_missing() {
  setup
  GAS_TART=no-such-tart run_vm
  assert_eq "$RC" 3
  assert_contains "$OUT" "Tart"
}

test_exits_3_without_the_prepared_machine() {
  setup
  rm "$TART_HOME_STUB/gas-install-base"
  run_vm
  assert_eq "$RC" 3
  assert_contains "$OUT" "prepare"
}

test_exits_3_when_the_machine_does_not_start() {
  setup
  sed 's/^  exec)$/  exec) exit 1/' "$(dirname "$VM_SCRIPT")/../tests/stubs/tart" > "$TEST_TMP/dead-tart"
  chmod +x "$TEST_TMP/dead-tart"
  GAS_TART="$TEST_TMP/dead-tart" GAS_BOOT_TIMEOUT=1 run_vm --only I01
  assert_eq "$RC" 3
  assert_eq "$(ls "$TART_HOME_STUB")" gas-install-base
}

test_refuses_a_version_that_is_not_newer() {
  setup
  sed -i.bak 's/v1.0.45/v1.0.46/' "$GH_HANDLER"
  run_vm
  assert_eq "$RC" 2
  assert_contains "$OUT" "not newer"
}

test_a_missing_new_file_is_refused() {
  setup
  rm "$TEST_TMP/files/gas-1.0.46.dmg"
  run_vm
  assert_eq "$RC" 2
  assert_contains "$OUT" "gas-1.0.46.dmg"
}
