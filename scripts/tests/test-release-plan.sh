#!/bin/bash

PLAN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/release-plan.sh"

setup() {
  new_repo 1.0.41 45
  git tag v1.0.41
  new_origin
  printf '    static let revision = 2\n' > Mac/App/WhatsNew.swift
  printf '    public static let revision = 2\n' > Sources/UsageEngine/WhatsNew.swift
  git add -A
  git commit -q -m "feat(panel): a shiny thing"
  PREV=$(git rev-parse HEAD)
  git commit -q --allow-empty -m "fix(panel): a small thing"
  HEAD_SHA=$(git rev-parse HEAD)
  push_dev
  git push -q origin --tags
  export GAS_REPO=gilador/gas GITHUB_ACTOR=gilador
  export PERM=admin CI_WINDOWS=success E2E=success DRAFTS=0 LATEST=v1.0.41 LATEST_ERR='' RELEASE_EXISTS='' NO_MAC='' BAD_USER=''
  unset GITHUB_TRIGGERING_ACTOR
  OUT="$TEST_TMP/out"
  cat > "$TEST_TMP/handler.sh" <<'H'
not_found() { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
gh_handle() {
  case "$*" in
    *"/permission"*)
      case "$*" in *"/$BAD_USER/"*) echo write ;; *) echo "$PERM" ;; esac ;;
    *"/check-runs"*)
      [ -z "$NO_MAC" ] && printf 'ci-mac\tsuccess\n'
      printf 'ci-scripts\tsuccess\nci-windows\t%s\ne2e-windows\t%s\n' "$CI_WINDOWS" "$E2E" ;;
    *"/releases/latest"*)
      [ "$LATEST_ERR" = 404 ] && not_found
      [ -z "$LATEST_ERR" ] || { echo "gh: boom (HTTP 500)" >&2; exit 1; }
      [ -n "$LATEST" ] || not_found
      echo "$LATEST" ;;
    *"/releases/tags/"*)
      [ -z "$RELEASE_EXISTS" ] || { echo "${RELEASE_EXISTS}"; exit 0; }
      not_found ;;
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

test_release_with_the_commit_of_dev() {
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

test_release_refuses_when_dev_moved() {
  setup
  assert_fails "$PLAN" --mode release --commit "$PREV" --out "$OUT"
  assert_contains "$LAST_ERR" "dev has moved"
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

test_refuses_when_a_draft_is_on_a_later_page() {
  setup
  export DRAFTS=$'0\n0\n1'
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
  push_dev
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "What's new"
}

test_refuses_a_bad_actor() {
  setup
  GITHUB_ACTOR='a/b' assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "GITHUB_ACTOR"
}

test_refuses_an_unknown_option() {
  setup
  assert_fails "$PLAN" --mode dry-run --out "$OUT" --bogus
  assert_contains "$LAST_ERR" "unknown option"
}

test_refuses_an_unknown_only() {
  setup
  assert_fails "$PLAN" --mode dry-run --out "$OUT" --only linux
  assert_contains "$LAST_ERR" "--only"
}

test_refuses_an_invalid_commit() {
  setup
  assert_fails "$PLAN" --mode release --commit "xyz;rm" --out "$OUT"
  assert_contains "$LAST_ERR" "--commit"
}

test_refuses_a_missing_check_run() {
  setup
  export NO_MAC=1
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "ci-mac has not run"
}

test_only_windows_ignores_mac_ci() {
  setup
  export NO_MAC=1
  "$PLAN" --mode dry-run --only windows --out "$OUT" >/dev/null
  assert_contains "$(cat "$OUT/plan.env")" "only=windows"
}

test_notes_since_limits_the_notes() {
  setup
  "$PLAN" --mode dry-run --notes-since "$PREV" --out "$OUT" >/dev/null
  case "$(cat "$OUT/notes.md")" in
    *"A shiny thing"*) assert_fail "notes should start after $PREV" ;;
  esac
}

test_refuses_a_bad_notes_since() {
  setup
  assert_fails "$PLAN" --mode dry-run --notes-since nope --out "$OUT"
  assert_contains "$LAST_ERR" "--notes-since"
}

test_no_latest_release_starts_at_the_first_commit() {
  setup
  export LATEST=""
  "$PLAN" --mode dry-run --no-whats-new both --out "$OUT" >/dev/null
  assert_contains "$(cat "$OUT/notes.md")" "A shiny thing"
}

test_stops_on_an_error_from_the_latest_release() {
  setup
  export LATEST_ERR=500
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "latest release"
}

test_refuses_a_release_without_a_tag() {
  setup
  export RELEASE_EXISTS=v1.0.42
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "release for v1.0.42"
}

test_stops_when_origin_tags_cannot_be_read() {
  setup
  REAL=$(command -v git)
  mkdir "$TEST_TMP/bin"
  printf '#!/bin/bash\n[ "$1" = ls-remote ] && exit 128\nexec "%s" "$@"\n' "$REAL" > "$TEST_TMP/bin/git"
  chmod +x "$TEST_TMP/bin/git"
  PATH="$TEST_TMP/bin:$PATH" assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "cannot read the tags"
}

test_a_non_admin_who_reran_is_refused() {
  setup
  export GITHUB_TRIGGERING_ACTOR=mallory BAD_USER=mallory
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "mallory is not an admin"
}

test_plans_dev_and_not_main() {
  setup
  assert_eq "$(git rev-parse origin/main)" "$(git rev-parse v1.0.41)"
  "$PLAN" --mode dry-run --out "$OUT" >/dev/null
  assert_contains "$(cat "$OUT/plan.env")" "commit=$HEAD_SHA"
}

test_refuses_when_main_is_not_in_dev() {
  setup
  git checkout -q --detach v1.0.41
  git commit -q --allow-empty -m "release: gas 1.0.40"
  git push -q origin HEAD:refs/heads/main
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "sync-dev.sh"
}

test_refuses_red_windows_journeys() {
  setup
  export E2E=failure
  assert_fails "$PLAN" --mode dry-run --out "$OUT"
  assert_contains "$LAST_ERR" "e2e-windows"
}

test_only_mac_ignores_windows_journeys() {
  setup
  export E2E=failure
  "$PLAN" --mode dry-run --only mac --out "$OUT" >/dev/null
}
