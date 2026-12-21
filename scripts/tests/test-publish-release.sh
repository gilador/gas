#!/bin/bash

PUBLISH="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/publish-release.sh"

make_assets() {
  local dir=$1 name
  mkdir -p "$dir"
  printf 'dmg bytes' > "$dir/gas-1.0.42.dmg"
  printf 'pkg bytes' > "$dir/gas-1.0.42.pkg"
  printf 'exe bytes' > "$dir/gas-1.0.42-windows-x64.exe"
  for name in gas-1.0.42.pkg gas-1.0.42-windows-x64.exe; do
    printf '%s  %s\n' "$(sha256_of "$dir/$name")" "$name" > "$dir/$name.sha256"
  done
}

setup() {
  new_repo 1.0.41 45
  git tag v1.0.41
  git commit -q --allow-empty -m "fix(panel): a small thing"
  COMMIT=$(git rev-parse HEAD)
  new_origin
  ORIGIN=$(git remote get-url origin)
  export ORIGIN
  export GAS_REPO=gilador/gas GAS_BUMP_NAME=gilador GAS_BUMP_EMAIL=noreply@example.com
  export STATE="$TEST_TMP/release.state" ASSETS="$TEST_TMP/assets"
  make_assets "$ASSETS"
  printf 'draft=1\ntarget=\nlatest=true\n' > "$STATE"
  printf 'cask "gas" do\n  version "1.0.41"\n  sha256 "%s"\n  url "https://example.com/gas-#{version}.dmg"\nend\n' "$(printf 0%.0s $(seq 64))" > "$TEST_TMP/cask.rb"
  export CASK_FILE="$TEST_TMP/cask.rb"
  cat > "$TEST_TMP/handler.sh" <<'H'
state() { sed -n "s/^$1=//p" "$STATE"; }
set_state() {
  grep -v "^$1=" "$STATE" > "$STATE.new" || true
  echo "$1=$2" >> "$STATE.new"
  mv "$STATE.new" "$STATE"
}
gh_handle() {
  case "$*" in
    "release view "*"--json url"*) echo "https://github.com/gilador/gas/releases/tag/v1.0.42" ;;
    "release view "*)
      [ -f "$STATE" ] || { echo "release not found" >&2; exit 1; }
      [ -z "${VIEW_ERR:-}" ] || { echo "gh: boom (HTTP 500)" >&2; exit 1; }
      if [ "$(state draft)" = 1 ]; then echo "true v1.0.42"; else echo "false v1.0.42"; fi ;;
    "release download "*)
      local dir="" pat="" prev=""
      for a in "$@"; do
        [ "$prev" = "-D" ] || [ "$prev" = "--dir" ] && dir=$a
        [ "$prev" = "-p" ] && pat=$a
        prev=$a
      done
      mkdir -p "$dir"
      if [ -n "$pat" ]; then cp "$ASSETS/$pat" "$dir/$pat"; else cp "$ASSETS"/* "$dir/"; fi ;;
    "release edit "*)
      local prev="" target=""
      for a in "$@"; do
        [ "$prev" = "--target" ] && target=$a
        prev=$a
      done
      set_state draft 0
      set_state target "$target"
      case "$*" in *"--latest=false"*) set_state latest false ;; *) set_state latest true ;; esac
      git --git-dir="$ORIGIN" tag "v1.0.42" "$target" ;;
    *"releases/latest"*)
      if [ "$(state draft)" = 0 ] && [ "$(state latest)" = true ]; then
        echo v1.0.42
        echo "${IMMUTABLE:-true}"
        ls "$ASSETS"
      else
        echo v1.0.41; echo true; echo gas-1.0.41.dmg
      fi ;;
    *"-X PUT"*)
      for a in "$@"; do case "$a" in content=*) printf '%s' "${a#content=}" | base64 --decode > "$CASK_FILE" ;; esac; done
      echo fakecommit ;;
    *"--jq .sha") echo filesha123 ;;
    *"--jq .content") base64 < "$CASK_FILE" ;;
    *) exit 1 ;;
  esac
}
H
  export GH_HANDLER="$TEST_TMP/handler.sh"
}

origin_main_log() { git --git-dir="$ORIGIN" log --format=%s main; }

test_pushes_the_bump_and_publishes_as_latest() {
  setup
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null
  local bump
  bump=$(git --git-dir="$ORIGIN" rev-parse main)
  assert_eq "$(git --git-dir="$ORIGIN" rev-parse main^)" "$COMMIT"
  assert_eq "$(git --git-dir="$ORIGIN" log -1 --format=%s main)" "release: gas 1.0.42"
  assert_eq "$(git --git-dir="$ORIGIN" log -1 --format=%an main)" "gilador"
  assert_eq "$(git --git-dir="$ORIGIN" diff main^ main | grep '^[+-][^+-]' | grep -vc 'MARKETING_VERSION\|CURRENT_PROJECT_VERSION' || true)" "0"
  assert_eq "$(git --git-dir="$ORIGIN" show main:project.yml | grep -c '"1.0.42"')" "2"
  assert_contains "$(cat "$GH_LOG")" "--target $bump --draft=false --latest"
  local edit put
  edit=$(grep -n 'release edit' "$GH_LOG" | head -1 | cut -d: -f1)
  put=$(grep -n -e '-X PUT' "$GH_LOG" | head -1 | cut -d: -f1)
  [ "$edit" -lt "$put" ] || assert_fail "the tap was written before the release was published"
  assert_contains "$(cat "$CASK_FILE")" 'version "1.0.42"'
}

test_stops_before_pushing_when_main_moved() {
  setup
  git commit -q --allow-empty -m "feat(panel): newer"
  git push -q origin main
  local before
  before=$(git --git-dir="$ORIGIN" rev-parse main)
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "main moved"
  assert_eq "$(git --git-dir="$ORIGIN" rev-parse main)" "$before"
  case "$(cat "$GH_LOG")" in *"release edit"*) assert_fail "published although main moved" ;; esac
}

test_rerun_after_the_push_does_not_bump_twice() {
  setup
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null
  printf 'draft=1\ntarget=\nlatest=true\n' > "$STATE"
  git --git-dir="$ORIGIN" tag -d v1.0.42 >/dev/null
  : > "$GH_LOG"
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null
  assert_eq "$(origin_main_log | grep -c '^release:')" "1"
  assert_contains "$(cat "$GH_LOG")" "release edit"
}

test_rerun_after_publishing_goes_on_with_homebrew() {
  setup
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null
  printf 'cask "gas" do\n  version "1.0.41"\n  sha256 "%s"\nend\n' "$(printf 0%.0s $(seq 64))" > "$CASK_FILE"
  : > "$GH_LOG"
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null
  case "$(cat "$GH_LOG")" in *"release edit"*) assert_fail "edited a published release" ;; esac
  assert_contains "$(cat "$GH_LOG")" "-X PUT"
  assert_eq "$(origin_main_log | grep -c '^release:')" "1"
}

test_windows_only_is_not_latest_and_skips_homebrew() {
  setup
  rm "$ASSETS/gas-1.0.42.dmg" "$ASSETS/gas-1.0.42.pkg" "$ASSETS/gas-1.0.42.pkg.sha256"
  "$PUBLISH" --only windows 1.0.42 46 "$COMMIT" >/dev/null
  assert_contains "$(cat "$GH_LOG")" "--draft=false --latest=false"
  case "$(cat "$GH_LOG")" in *"-X PUT"*|*"-p gas-"*) assert_fail "touched Homebrew" ;; esac
}

test_refuses_a_draft_with_a_wrong_file() {
  setup
  printf 'tampered' > "$ASSETS/gas-1.0.42.pkg"
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "does not match"
  assert_eq "$(origin_main_log | grep -c '^release:' || true)" "0"
}

test_stops_without_a_draft() {
  setup
  rm "$STATE"
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "no draft for v1.0.42"
}

test_stops_on_an_unknown_answer_when_reading_the_release() {
  setup
  export VIEW_ERR=1
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "cannot read the release"
  assert_eq "$(origin_main_log | grep -c '^release:' || true)" "0"
}

test_stops_when_the_release_is_not_immutable() {
  setup
  export IMMUTABLE=false
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "not immutable"
}

test_stops_without_the_bump_identity() {
  setup
  unset GAS_BUMP_EMAIL
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "GAS_BUMP_EMAIL"
}

test_rejects_a_short_commit() {
  setup
  assert_fails "$PUBLISH" 1.0.42 46 "${COMMIT:0:9}"
  assert_contains "$LAST_ERR" "full 40"
}
