#!/bin/bash

SET="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/set-version.sh"
NEXT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/next-version.sh"

test_set_version_changes_only_version_lines() {
  new_repo 1.0.41 45
  "$SET" 1.0.42 46
  assert_eq "$(git diff --numstat | awk '{print $1+$2, $3}')" "8 project.yml"
  assert_eq "$(grep -c 'MARKETING_VERSION: "1.0.42"' project.yml)" "2"
  assert_eq "$(grep -c 'CURRENT_PROJECT_VERSION: "46"' project.yml)" "2"
  assert_eq "$(grep -c 'SWIFT_VERSION: "5.9"' project.yml)" "2"
}

test_set_version_refuses_a_bad_version() {
  new_repo 1.0.41 45
  assert_fails "$SET" abc 46
  assert_fails "$SET" 1.0.42 x
  assert_fails "$SET" 1.0.42 0
  assert_fails "$SET" 1 46
  assert_eq "$(git status --porcelain)" ""
}

test_next_version_counts_on() {
  new_repo 1.0.41 45
  git tag v1.0.41
  assert_eq "$("$NEXT")" "version=1.0.42
build=46"
}

test_next_version_counts_on_from_a_higher_tag_that_is_not_latest() {
  new_repo 1.0.40 44
  git tag v1.0.40
  "$SET" 1.0.39 43
  git commit -q -am "chore: older numbers"
  assert_eq "$("$NEXT")" "version=1.0.41
build=45"
}

test_next_version_takes_a_given_version() {
  new_repo 1.0.41 45
  git tag v1.0.41
  assert_eq "$("$NEXT" 1.1.0)" "version=1.1.0
build=46"
}

test_next_version_refuses_a_bad_version() {
  new_repo 1.0.41 45
  assert_fails "$NEXT" 1.x
}

test_next_version_refuses_a_hostile_build() {
  new_repo 1.0.41 45
  sed 's/CURRENT_PROJECT_VERSION: "45"/CURRENT_PROJECT_VERSION: "a[$(touch pwned)]"/' project.yml > project.yml.new
  mv project.yml.new project.yml
  assert_fails "$NEXT"
  [ ! -e pwned ] || assert_fail "command in project.yml ran"
}
