#!/bin/bash

CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/check-whats-new.sh"

commit_with() {
  printf '%s\n' "$2" >> "$1"
  git add -A
  git commit -q -m "$3"
}

set_rev() {
  printf '%s static let revision = %s\n' "$2" "$3" > "$1"
}

test_no_feature_passes() {
  new_repo 1.0.1 1
  commit_with notes.txt a "fix(panel): a fix"
  "$CHECK" HEAD~1 HEAD
}

test_feature_with_both_raised_passes() {
  new_repo 1.0.1 1
  set_rev Mac/App/WhatsNew.swift "" 2
  set_rev Sources/UsageEngine/WhatsNew.swift public 2
  commit_with notes.txt a "feat(panel): a feature"
  "$CHECK" HEAD~1 HEAD
}

test_feature_with_only_mac_raised_names_windows() {
  new_repo 1.0.1 1
  set_rev Mac/App/WhatsNew.swift "" 2
  commit_with notes.txt a "feat(panel): a feature"
  assert_fails "$CHECK" HEAD~1 HEAD
  assert_contains "$LAST_ERR" "Sources/UsageEngine/WhatsNew.swift"
  assert_contains "$LAST_ERR" "feat(panel): a feature"
}

test_feature_with_only_windows_raised_names_mac() {
  new_repo 1.0.1 1
  set_rev Sources/UsageEngine/WhatsNew.swift public 2
  commit_with notes.txt a "feat(panel): a feature"
  assert_fails "$CHECK" HEAD~1 HEAD
  assert_contains "$LAST_ERR" "Mac/App/WhatsNew.swift"
}

test_skip_windows_passes_with_only_mac_raised() {
  new_repo 1.0.1 1
  set_rev Mac/App/WhatsNew.swift "" 2
  commit_with notes.txt a "feat(panel): a feature"
  "$CHECK" --skip windows HEAD~1 HEAD
}

test_skip_both_passes() {
  new_repo 1.0.1 1
  commit_with notes.txt a "feat(panel): a feature"
  "$CHECK" --skip both HEAD~1 HEAD
}

test_windows_list_missing_at_from_ref_counts_as_zero() {
  new_repo 1.0.1 1
  git rm -q Sources/UsageEngine/WhatsNew.swift
  git commit -q -m "chore: drop windows list"
  set_rev Mac/App/WhatsNew.swift "" 2
  mkdir -p Sources/UsageEngine
  set_rev Sources/UsageEngine/WhatsNew.swift public 1
  commit_with notes.txt a "feat(panel): a feature"
  "$CHECK" HEAD~1 HEAD
}

test_refuses_a_non_numeric_revision() {
  new_repo 1.0.1 1
  set_rev Mac/App/WhatsNew.swift "" 2
  set_rev Sources/UsageEngine/WhatsNew.swift public 2x
  commit_with notes.txt a "feat(panel): a feature"
  assert_fails "$CHECK" HEAD~1 HEAD
  assert_contains "$LAST_ERR" "Sources/UsageEngine/WhatsNew.swift"
}
