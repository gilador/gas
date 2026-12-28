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
  new_origin
  git commit -q --allow-empty -m "fix(panel): a small thing"
  COMMIT=$(git rev-parse HEAD)
  push_dev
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
      if [ -n "${WRONG_TAG:-}" ]; then target=$(git --git-dir="$ORIGIN" rev-parse "$target^"); fi
      git --git-dir="$ORIGIN" tag "v1.0.42" "$target" ;;
    *"releases/latest"*)
      if { [ "$(state draft)" = 0 ] && [ "$(state latest)" = true ]; } || [ -n "${FORCE_LATEST:-}" ]; then
        echo v1.0.42
        echo "${IMMUTABLE:-true}"
        ls "$ASSETS"
        [ -z "${EXTRA_ASSET:-}" ] || echo extra.zip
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

test_rerun_after_publishing_works_when_main_moved_since() {
  setup
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null
  local bump
  bump=$(origin_main)
  git pull -q --ff-only origin main
  git commit -q --allow-empty -m "feat(panel): newer"
  git push -q origin main
  printf 'cask "gas" do\n  version "1.0.41"\n  sha256 "%s"\nend\n' "$(printf 0%.0s $(seq 64))" > "$CASK_FILE"
  local before
  before=$(origin_main)
  : > "$GH_LOG"
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null
  case "$(cat "$GH_LOG")" in *"release edit"*) assert_fail "edited a published release" ;; esac
  assert_contains "$(cat "$GH_LOG")" "-X PUT"
  assert_eq "$(origin_main)" "$before"
  assert_eq "$(origin_main_log | grep -c '^release:')" "1"
  assert_eq "$(git --git-dir="$ORIGIN" rev-parse v1.0.42)" "$bump"
}

test_publishes_targeting_the_bump_when_main_moved_after_it() {
  setup
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null
  local bump
  bump=$(origin_main)
  git pull -q --ff-only origin main
  git commit -q --allow-empty -m "feat(panel): newer"
  git push -q origin main
  printf 'draft=1\ntarget=\nlatest=true\n' > "$STATE"
  git --git-dir="$ORIGIN" tag -d v1.0.42 >/dev/null
  local before
  before=$(origin_main)
  : > "$GH_LOG"
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null
  assert_contains "$(cat "$GH_LOG")" "--target $bump --draft=false"
  assert_eq "$(origin_main)" "$before"
  assert_eq "$(origin_main_log | grep -c '^release:')" "1"
  assert_eq "$(git --git-dir="$ORIGIN" rev-parse v1.0.42)" "$bump"
}

test_stops_when_the_tag_lands_on_the_wrong_commit() {
  setup
  export WRONG_TAG=1 GAS_TAG_WAIT=0
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "its tag on origin is not on the bump"
  assert_contains "$LAST_ERR" "delete nothing"
  case "$(cat "$GH_LOG")" in *"-X PUT"*) assert_fail "touched Homebrew" ;; esac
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

origin_main() { git --git-dir="$ORIGIN" rev-parse main; }

bump_on_origin() {
  local subject=$1
  GAS_ROOT="$PWD" "$(dirname "$PUBLISH")/set-version.sh" 1.0.42 46
  git commit -q -a -m "$subject"
  git push -q origin main
}

wrap_git() {
  local real
  real=$(command -v git)
  mkdir -p "$TEST_TMP/bin"
  cat > "$TEST_TMP/bin/git" <<W
#!/bin/bash
real="$real"
case " \$* " in
  *" push "*)
    case "\$WRAP" in
      reject)
        tree=\$("\$real" --git-dir="$ORIGIN" rev-parse 'main^{tree}')
        c=\$(GIT_AUTHOR_NAME=x GIT_AUTHOR_EMAIL=x@x GIT_COMMITTER_NAME=x GIT_COMMITTER_EMAIL=x@x "\$real" --git-dir="$ORIGIN" commit-tree "\$tree" -p main -m other)
        "\$real" --git-dir="$ORIGIN" update-ref refs/heads/main "\$c"
        exec "\$real" "\$@" ;;
      fail)
        echo "fatal: unable to access 'https://x-access-token:SECRETVALUE@github.com/gilador/gas/': boom" >&2
        exit 1 ;;
      lie)
        "\$real" "\$@"
        exit 1 ;;
    esac ;;
esac
exec "\$real" "\$@"
W
  chmod +x "$TEST_TMP/bin/git"
  export PATH="$TEST_TMP/bin:$PATH"
}

test_push_rejected_because_main_moved() {
  setup
  wrap_git
  export WRAP=reject
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "main moved"
  assert_eq "$(origin_main_log | grep -c '^release:' || true)" "0"
  case "$(cat "$GH_LOG")" in *"release edit"*) assert_fail "published" ;; esac
}

test_push_failing_for_another_reason_gives_no_destructive_advice() {
  setup
  wrap_git
  export WRAP=fail
  local before
  before=$(origin_main)
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "push failed, try again"
  case "$LAST_ERR" in *"main moved"*|*"delete the draft"*|*SECRETVALUE*) assert_fail "wrong advice or a leak: $LAST_ERR" ;; esac
  assert_eq "$(origin_main)" "$before"
}

test_push_that_reached_the_server_counts_as_success() {
  setup
  wrap_git
  export WRAP=lie
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null 2>&1
  assert_eq "$(origin_main_log | grep -c '^release:')" "1"
  assert_contains "$(cat "$GH_LOG")" "release edit"
}

test_published_release_with_a_tag_off_the_bump_stops() {
  setup
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null
  git --git-dir="$ORIGIN" tag -d v1.0.42 >/dev/null
  git --git-dir="$ORIGIN" tag v1.0.42 "$COMMIT"
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "not on the bump"
}

test_published_release_with_main_still_on_the_commit_stops_before_pushing() {
  setup
  git push -q origin "$COMMIT:refs/heads/main"
  printf 'draft=0\ntarget=\nlatest=true\n' > "$STATE"
  local before
  before=$(origin_main)
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "bump is not on main"
  assert_eq "$(origin_main)" "$before"
}

test_draft_with_a_tag_at_another_commit_stops_before_pushing() {
  setup
  git --git-dir="$ORIGIN" tag v1.0.42 "$COMMIT"
  local before
  before=$(origin_main)
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "already exists on origin"
  assert_eq "$(origin_main)" "$before"
  case "$(cat "$GH_LOG")" in *"release edit"*) assert_fail "published" ;; esac
}

test_reuse_with_a_wrong_parent_stops() {
  setup
  git commit -q --allow-empty -m "fix(panel): another"
  bump_on_origin "release: gas 1.0.42"
  local before
  before=$(origin_main)
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "main moved"
  assert_eq "$(origin_main)" "$before"
}

test_reuse_with_a_wrong_subject_stops() {
  setup
  bump_on_origin "chore: something"
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "main moved"
}

test_reuse_with_a_wrong_tree_stops() {
  setup
  git commit -q --allow-empty -m "release: gas 1.0.42"
  git push -q origin main
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "main moved"
  case "$(cat "$GH_LOG")" in *"release edit"*) assert_fail "published" ;; esac
}

test_windows_only_stops_when_it_is_the_latest() {
  setup
  rm "$ASSETS/gas-1.0.42.dmg" "$ASSETS/gas-1.0.42.pkg" "$ASSETS/gas-1.0.42.pkg.sha256"
  export FORCE_LATEST=1
  assert_fails "$PUBLISH" --only windows 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "must not be"
}

test_mac_only_publishes_with_homebrew() {
  setup
  rm "$ASSETS/gas-1.0.42-windows-x64.exe" "$ASSETS/gas-1.0.42-windows-x64.exe.sha256"
  "$PUBLISH" --only mac 1.0.42 46 "$COMMIT" >/dev/null
  assert_contains "$(cat "$GH_LOG")" "--draft=false --latest"
  assert_contains "$(cat "$GH_LOG")" "-X PUT"
}

test_readback_with_a_wrong_asset_set_stops() {
  setup
  export EXTRA_ASSET=1
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "not the expected set"
  case "$(cat "$GH_LOG")" in *"-X PUT"*) assert_fail "touched Homebrew" ;; esac
}

test_rejects_a_version_with_a_newline() {
  setup
  assert_fails "$PUBLISH" "$(printf '1.0.42\nx')" 46 "$COMMIT"
  assert_contains "$LAST_ERR" "version must look like"
}

test_rejects_a_four_part_version() {
  setup
  assert_fails "$PUBLISH" 1.0.42.1 46 "$COMMIT"
  assert_contains "$LAST_ERR" "version must look like"
}

make_sums() {
  (cd "$ASSETS" && for f in *; do printf '%s  %s\n' "$(sha256_of "$f")" "$f"; done | LC_ALL=C sort) > "$TEST_TMP/SHA256SUMS"
}

test_matching_sums_publish() {
  setup
  make_sums
  "$PUBLISH" --expect-sums "$TEST_TMP/SHA256SUMS" 1.0.42 46 "$COMMIT" >/dev/null
  assert_eq "$(origin_main_log | grep -c '^release:')" "1"
}

test_a_changed_byte_stops_before_pushing() {
  setup
  make_sums
  printf 'dmg bytez' > "$ASSETS/gas-1.0.42.dmg"
  local before
  before=$(git --git-dir="$ORIGIN" rev-parse main)
  assert_fails "$PUBLISH" --expect-sums "$TEST_TMP/SHA256SUMS" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "not the files that were built"
  assert_eq "$(git --git-dir="$ORIGIN" rev-parse main)" "$before"
}

test_an_extra_sums_line_stops() {
  setup
  make_sums
  printf '%s  gas-1.0.42-extra.zip\n' "$(printf a%.0s $(seq 64))" >> "$TEST_TMP/SHA256SUMS"
  local before
  before=$(git --git-dir="$ORIGIN" rev-parse main)
  assert_fails "$PUBLISH" --expect-sums "$TEST_TMP/SHA256SUMS" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "not the files that were built"
  assert_eq "$(git --git-dir="$ORIGIN" rev-parse main)" "$before"
}

test_a_missing_sums_line_stops() {
  setup
  make_sums
  grep -v 'windows-x64.exe$' "$TEST_TMP/SHA256SUMS" > "$TEST_TMP/short"
  local before
  before=$(git --git-dir="$ORIGIN" rev-parse main)
  assert_fails "$PUBLISH" --expect-sums "$TEST_TMP/short" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "not the files that were built"
  assert_eq "$(git --git-dir="$ORIGIN" rev-parse main)" "$before"
}

test_a_malformed_sums_line_stops() {
  setup
  make_sums
  echo "garbage" >> "$TEST_TMP/SHA256SUMS"
  assert_fails "$PUBLISH" --expect-sums "$TEST_TMP/SHA256SUMS" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "not '<sha256>  <name>'"
}

test_moves_main_over_every_dev_commit() {
  setup
  git commit -q --allow-empty -m "feat(panel): two"
  git commit -q --allow-empty -m "feat(panel): three"
  push_dev
  local tip
  tip=$(git rev-parse HEAD)
  "$PUBLISH" 1.0.42 46 "$tip" >/dev/null
  assert_eq "$(git --git-dir="$ORIGIN" rev-parse main^)" "$tip"
  assert_eq "$(git --git-dir="$ORIGIN" rev-list --count "$(git rev-parse v1.0.41)..main")" "4"
}

test_dev_moving_does_not_stop_the_release() {
  setup
  git commit -q --allow-empty -m "feat(panel): newer"
  push_dev
  "$PUBLISH" 1.0.42 46 "$COMMIT" >/dev/null
  assert_eq "$(git --git-dir="$ORIGIN" rev-parse main^)" "$COMMIT"
  case "$(origin_main_log)" in *"feat(panel): newer"*) assert_fail "released a commit that was not approved" ;; esac
}

test_stops_when_main_has_a_commit_dev_lacks() {
  setup
  git checkout -q --detach v1.0.41
  git commit -q --allow-empty -m "fix(panel): straight to main"
  git push -q origin HEAD:refs/heads/main
  local before
  before=$(origin_main)
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "main moved"
  assert_eq "$(origin_main)" "$before"
  case "$(cat "$GH_LOG")" in *"release edit"*) assert_fail "published" ;; esac
}

test_published_release_with_main_behind_stops() {
  setup
  printf 'draft=0\ntarget=\nlatest=true\n' > "$STATE"
  local before
  before=$(origin_main)
  assert_fails "$PUBLISH" 1.0.42 46 "$COMMIT"
  assert_contains "$LAST_ERR" "bump is not on main"
  assert_eq "$(origin_main)" "$before"
}
