#!/bin/bash

CLEAN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/clean-checks.sh"

setup() {
  export GAS_REPO=gilador/gas JOBS="$1" NOTES="${2:-}"
  cat > "$TEST_TMP/handler.sh" <<'H'
gh_handle() {
  case "$*" in
    *"/jobs?"*) printf "$JOBS" ;;
    *"/annotations"*) echo "$NOTES" ;;
    *"-X DELETE"*|*"/rerun-failed-jobs"*) ;;
    *) exit 1 ;;
  esac
}
H
  export GH_HANDLER="$TEST_TMP/handler.sh"
}

changes() { grep -E -- '-X (DELETE|POST)' "$GH_LOG" || true; }
REMOVED="api -X DELETE repos/gilador/gas/actions/runs/7"
RESTARTED="api -X POST repos/gilador/gas/actions/runs/7/rerun-failed-jobs"

test_a_run_without_a_machine_is_restarted() {
  setup '1\tcancelled\t0\n' "The job was not acquired by Runner of type hosted even after multiple attempts"
  "$CLEAN" 7 3 failure >/dev/null
  assert_eq "$(changes)" "$RESTARTED"
}

test_a_run_without_a_machine_is_removed_after_three_restarts() {
  setup '1\tcancelled\t0\n'
  "$CLEAN" 7 4 failure >/dev/null
  assert_eq "$(changes)" "$REMOVED"
}

test_a_replaced_run_is_removed() {
  setup '1\tcancelled\t0\n2\tcancelled\t9\n3\tsuccess\t6\n' "Canceling since a higher priority waiting request exists"
  "$CLEAN" 7 1 cancelled >/dev/null
  assert_eq "$(changes)" "$REMOVED"
}

test_a_real_failure_stays() {
  setup '1\tcancelled\t0\n2\tfailure\t8\n'
  "$CLEAN" 7 1 failure >/dev/null
  "$CLEAN" 7 1 cancelled >/dev/null
  assert_eq "$(changes)" ""
}

test_a_run_that_ran_out_of_time_stays() {
  setup '1\tcancelled\t9\n' "The job has exceeded the maximum execution time of 1h0m0s"
  "$CLEAN" 7 1 cancelled >/dev/null
  assert_eq "$(changes)" ""
}

test_a_failure_without_failed_jobs_stays() {
  setup '1\tsuccess\t9\n'
  "$CLEAN" 7 1 failure >/dev/null
  assert_eq "$(changes)" ""
}
