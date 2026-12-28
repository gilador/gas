#!/bin/bash

SYNC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/sync-dev.sh"

setup() {
  new_repo 1.0.41 45
  new_origin
  push_dev
  ORIGIN=$(git remote get-url origin)
  export ORIGIN
  "$(dirname "$SYNC")/set-version.sh" 1.0.42 46
  git commit -q -am "release: gas 1.0.42"
  MAIN=$(git rev-parse HEAD)
  git push -q origin main
  git checkout -q -B work origin/dev
}

origin_ref() { git --git-dir="$ORIGIN" rev-parse "$1"; }

dev_moves() {
  git commit -q --allow-empty -m "feat(panel): newer"
  push_dev
}

test_fast_forwards_dev() {
  setup
  "$SYNC" >/dev/null
  assert_eq "$(origin_ref dev)" "$MAIN"
}

test_does_nothing_when_dev_has_main() {
  setup
  git merge -q --ff-only "$MAIN"
  dev_moves
  local before
  before=$(origin_ref dev)
  "$SYNC" >/dev/null
  assert_eq "$(origin_ref dev)" "$before"
}

test_merges_when_dev_moved() {
  setup
  dev_moves
  local before
  before=$(origin_ref dev)
  "$SYNC" >/dev/null
  assert_eq "$(git --git-dir="$ORIGIN" log -1 --format='%P|%s' dev)" "$before $MAIN|chore: merge main into dev"
  assert_contains "$(git --git-dir="$ORIGIN" show dev:project.yml)" '"1.0.42"'
}

test_uses_the_bump_identity_when_set() {
  setup
  dev_moves
  GAS_BUMP_NAME=gilador GAS_BUMP_EMAIL=noreply@example.com "$SYNC" >/dev/null
  assert_eq "$(git --git-dir="$ORIGIN" log -1 --format='%an %ae %cn' dev)" "gilador noreply@example.com gilador"
}

test_retries_when_dev_moves_during_the_push() {
  setup
  local real
  real=$(command -v git)
  mkdir "$TEST_TMP/bin"
  cat > "$TEST_TMP/bin/git" <<W
#!/bin/bash
real="$real"
case " \$* " in
  *" push "*)
    if [ ! -e "$TEST_TMP/moved" ]; then
      touch "$TEST_TMP/moved"
      tree=\$("\$real" --git-dir="$ORIGIN" rev-parse 'dev^{tree}')
      c=\$(GIT_AUTHOR_NAME=x GIT_AUTHOR_EMAIL=x@x GIT_COMMITTER_NAME=x GIT_COMMITTER_EMAIL=x@x "\$real" --git-dir="$ORIGIN" commit-tree "\$tree" -p dev -m "feat: meanwhile")
      "\$real" --git-dir="$ORIGIN" update-ref refs/heads/dev "\$c"
    fi ;;
esac
exec "\$real" "\$@"
W
  chmod +x "$TEST_TMP/bin/git"
  PATH="$TEST_TMP/bin:$PATH" "$SYNC" >/dev/null 2>&1
  local log
  log=$(git --git-dir="$ORIGIN" log --format=%s dev)
  assert_contains "$log" "feat: meanwhile"
  assert_contains "$log" "release: gas 1.0.42"
}

test_a_conflict_leaves_dev_alone() {
  setup
  "$(dirname "$SYNC")/set-version.sh" 9.9.9 99
  git commit -q -am "chore: another version"
  push_dev
  local before
  before=$(origin_ref dev)
  assert_fails "$SYNC"
  assert_contains "$LAST_ERR" "merge main into dev by hand"
  assert_eq "$(origin_ref dev)" "$before"
  assert_eq "$(git worktree list | wc -l | tr -d ' ')" "1"
}
