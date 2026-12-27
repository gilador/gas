#!/bin/bash

GUEST_SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/mac/install-tests-guest.sh"

fake_sysctl() {
  mkdir -p "$TEST_TMP/bin"
  printf '#!/bin/bash\necho %s\n' "$1" > "$TEST_TMP/bin/sysctl"
  printf '#!/bin/bash\necho "$0 $*" >> "%s"\n' "$TEST_TMP/touched" > "$TEST_TMP/bin/sudo"
  chmod +x "$TEST_TMP/bin/"*
  export PATH="$TEST_TMP/bin:$PATH"
}

test_the_guest_refuses_outside_a_virtual_machine() {
  fake_sysctl 0
  GAS_INSTALL_TESTS=1 assert_fails "$GUEST_SCRIPT" I01 "$TEST_TMP" 1.0.46 1.0.45
  assert_contains "$LAST_ERR" "virtual machine"
  [ ! -e "$TEST_TMP/touched" ] || assert_fail "it used sudo"
}

test_the_guest_refuses_without_the_switch() {
  fake_sysctl 1
  assert_fails "$GUEST_SCRIPT" I01 "$TEST_TMP" 1.0.46 1.0.45
  assert_contains "$LAST_ERR" "GAS_INSTALL_TESTS"
  [ ! -e "$TEST_TMP/touched" ] || assert_fail "it used sudo"
}
