#!/bin/bash

PLAN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/release-plan.sh"

setup() {
  new_repo 1.0.41 45
  git tag v1.0.41
  printf '    static let revision = 2\n' > Mac/App/WhatsNew.swift
  printf '    public static let revision = 2\n' > Sources/UsageEngine/WhatsNew.swift
  git add -A
  git commit -q -m "feat(panel): a shiny thing"
  PREV=$(git rev-parse HEAD)
  git commit -q --allow-empty -m "fix(panel): a small thing"
  HEAD_SHA=$(git rev-parse HEAD)
  new_origin
  git push -q origin --tags
  export GAS_REPO=gilador/gas GITHUB_ACTOR=gilador
  export PERM=admin CI_WINDOWS=success DRAFTS=0 LATEST=v1.0.41
  OUT="$TEST_TMP/out"
  cat > "$TEST_TMP/handler.sh" <<'H'
gh_handle() {
  case "$*" in
    *"release view"*"--json tagName"*) [ -n "$LATEST" ] || exit 1; echo "$LATEST" ;;
    "release view"*) exit 1 ;;
    *"/permission"*) echo "$PERM" ;;
    *"/check-runs"*) printf 'ci-scripts\tsuccess\nci-mac\tsuccess\nci-windows\t%s\n' "$CI_WINDOWS" ;;
    *"/releases"*) echo "$DRAFTS" ;;
    *) exit 1 ;;
  esac
}
H
  export GH_HANDLER="$TEST_TMP/handler.sh"
}

test_dry_run_writes_version_commit_and_notes() {
  setup
  "$PLAN" --mode dry-run --out "$OUT" >/dev/null
  assert_eq "$(cat "$OUT/plan.env")" "version=1.0.42
build=46
commit=$HEAD_SHA
latest_tag=v1.0.41
only="
  assert_contains "$(cat "$OUT/notes.md")" "A shiny thing"
}

test_release_with_the_commit_of_main() {
  setup
  "$PLAN" --mode release --commit "${HEAD_SHA:0:9}" --out "$OUT" --only mac >/dev/null
  assert_contains "$(cat "$OUT/plan.env")" "only=mac"
}

test_refuses_a_non_admin() {
  setup
  export PERM=write
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "admin"
}

test_release_refuses_when_main_moved() {
  setup
  assert_fails "$PLAN" --mode release --commit "$PREV" --out "$OUT"
  assert_contains "$LAST_ERR" "main"
}

test_release_needs_a_commit() {
  setup
  assert_fails "$PLAN" --mode release --out "$OUT"
  assert_contains "$LAST_ERR" "--commit"
}

test_refuses_red_ci() {
  setup
  export CI_WINDOWS=failure
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "ci-windows"
}

test_only_mac_ignores_windows_ci() {
  setup
  export CI_WINDOWS=failure
  "$PLAN" --mode dry-run --only mac --out "$OUT" >/dev/null
}

test_refuses_while_a_draft_waits() {
  setup
  export DRAFTS=1
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "draft"
}

test_refuses_with_no_new_commits() {
  setup
  git tag -d v1.0.41 >/dev/null
  git tag v1.0.41 "$HEAD_SHA"
  git push -q -f origin v1.0.41
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "new commit"
}

test_refuses_an_existing_tag() {
  setup
  git tag v1.0.42 "$PREV"
  git push -q origin v1.0.42
  assert_fails "$PLAN" --mode dry-run --version 1.0.42 --out "$OUT"
  assert_contains "$LAST_ERR" "v1.0.42"
}

test_refuses_a_stale_whats_new() {
  setup
  printf '    static let revision = 1\n' > Mac/App/WhatsNew.swift
  git commit -q -am "fix: back"
  git push -q origin main
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "What's new"
}

test_refuses_a_bad_actor_and_unknown_option() {
  setup
  GITHUB_ACTOR='a/b' assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_fails "$PLAN" --mode dry-run --out "$OUT" --bogus
  assert_fails "$PLAN" --mode dry-run --out "$OUT" --only linux
}
