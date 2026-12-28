#!/bin/bash

LAST_ERR=""

assert_fail() { echo "  $*" >&2; exit 1; }

assert_eq() {
  [ "$1" = "$2" ] || assert_fail "expected '$2', got '$1'"
}

assert_contains() {
  case "$1" in
    *"$2"*) ;;
    *) assert_fail "expected to find '$2' in '$1'" ;;
  esac
}

assert_fails() {
  if LAST_ERR=$("$@" 2>&1 >/dev/null); then
    assert_fail "expected failure: $*"
  fi
}

new_repo() {
  local dir
  dir=$(mktemp -d "${TEST_TMP:-${TMPDIR:-/tmp}}/repo.XXXXXX")
  cd "$dir"
  git init -q -b main
  git config user.name "Test"
  git config user.email "test@example.com"
  mkdir -p Mac/App Sources/UsageEngine
  cat > project.yml <<YML
name: AgentUsage
targets:
  AgentUsageApp:
    settings:
      base:
        MARKETING_VERSION: "$1"
        CURRENT_PROJECT_VERSION: "$2"
        SWIFT_VERSION: "5.9"
  AgentUsageWidget:
    settings:
      base:
        MARKETING_VERSION: "$1"
        CURRENT_PROJECT_VERSION: "$2"
        SWIFT_VERSION: "5.9"
YML
  printf '    static let revision = 1\n' > Mac/App/WhatsNew.swift
  printf '    public static let revision = 1\n' > Sources/UsageEngine/WhatsNew.swift
  git add -A
  git commit -q -m "chore: initial"
  export GAS_ROOT="$dir"
}

new_origin() {
  local origin
  origin=$(mktemp -d "${TEST_TMP:-${TMPDIR:-/tmp}}/origin.XXXXXX")
  git init -q --bare -b main "$origin"
  git remote add origin "$origin"
  git push -q origin main
}

push_dev() { git push -q origin HEAD:refs/heads/dev; }

sha256_of() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | cut -d' ' -f1
  else
    sha256sum "$1" | cut -d' ' -f1
  fi
}
