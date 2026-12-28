#!/bin/bash
# Restarts a finished run that got no GitHub machine, and removes a cancelled one, so neither shows as a failure.
set -euo pipefail

MAX_RESTARTS=3

fail() { echo "clean-checks.sh: $*" >&2; exit 1; }

[ $# -eq 3 ] || fail "usage: clean-checks.sh <run id> <attempt> <conclusion>"
RUN=$1 ATTEMPT=$2 CONCLUSION=$3
[[ "$RUN" =~ ^[0-9]+$ ]] || fail "the run id must be a number"
[[ "$ATTEMPT" =~ ^[0-9]+$ ]] || fail "the attempt must be a number"
API="repos/${GAS_REPO:?}"

remove() {
  gh api -X DELETE "$API/actions/runs/$RUN" >/dev/null || fail "cannot remove run $RUN"
  echo "removed run $RUN: $1"
}

JOBS=$(gh api "$API/actions/runs/$RUN/jobs?per_page=100" --jq '.jobs[] | [.id, .conclusion, (.steps | length)] | @tsv') || fail "cannot read the jobs of run $RUN"

CANCELLED="" NO_MACHINE=""
while IFS=$'\t' read -r ID RESULT STEPS; do
  case "$RESULT" in
    success|skipped|neutral|"") ;;
    cancelled)
      CANCELLED="$CANCELLED $ID"
      [ "$STEPS" != 0 ] || NO_MACHINE="$NO_MACHINE $ID" ;;
    *) echo "run $RUN has a real failure, it stays"; exit 0 ;;
  esac
done <<<"$JOBS"

for ID in $CANCELLED; do
  NOTES=$(gh api "$API/check-runs/$ID/annotations" --jq '.[].message') || fail "cannot read the notes of job $ID"
  case "$NOTES" in
    *"exceeded the maximum execution time"*) echo "job $ID ran out of time, run $RUN stays"; exit 0 ;;
  esac
done

case "$CONCLUSION" in
  cancelled) remove "it was cancelled" ;;
  failure)
    if [ -z "$NO_MACHINE" ] || [ "$NO_MACHINE" != "$CANCELLED" ]; then
      echo "run $RUN is not a missing machine, it stays"
    elif [ "$ATTEMPT" -le "$MAX_RESTARTS" ]; then
      gh api -X POST "$API/actions/runs/$RUN/rerun-failed-jobs" >/dev/null || fail "cannot restart run $RUN"
      echo "restarted run $RUN after attempt $ATTEMPT: it got no machine"
    else
      remove "it got no machine in $ATTEMPT attempts"
    fi ;;
  *) echo "run $RUN is $CONCLUSION, nothing to do" ;;
esac
