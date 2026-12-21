#!/bin/bash
set -euo pipefail

fail() { echo "next-version.sh: $*" >&2; exit 1; }

VERSION_RE='^[0-9]+(\.[0-9]+){1,3}$'
is_version() { printf '%s\n' "$1" | grep -Eq "$VERSION_RE"; }
is_number() { printf '%s\n' "$1" | grep -Eq '^[0-9]+$'; }

[ $# -le 1 ] || fail "usage: next-version.sh [version]"
VERSION="${1:-}"
if [ -n "$VERSION" ]; then
  is_version "$VERSION" || fail "version must look like 1.0.42, got '$VERSION'"
fi

cd "${GAS_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"

CURRENT=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml | head -1)
BUILD=$(sed -n 's/.*CURRENT_PROJECT_VERSION: "\(.*\)"/\1/p' project.yml | head -1)
is_version "$CURRENT" || fail "project.yml has no valid MARKETING_VERSION"
is_number "$BUILD" || fail "project.yml has no valid CURRENT_PROJECT_VERSION"
BASE="$CURRENT"
BASE_BUILD="$BUILD"

HIGHEST_TAG=$(git tag -l 'v[0-9]*' --sort=-v:refname | grep -E '^v[0-9]+(\.[0-9]+){1,3}$' | head -1 || true)
if [ -n "$HIGHEST_TAG" ] && [ "${HIGHEST_TAG#v}" != "$CURRENT" ] && [ "$(printf '%s\n%s\n' "${HIGHEST_TAG#v}" "$CURRENT" | sort -V | tail -1)" = "${HIGHEST_TAG#v}" ]; then
  BASE="${HIGHEST_TAG#v}"
  is_version "$BASE" || fail "tag $HIGHEST_TAG is not a version"
  TAG_BUILD=$(git show "$HIGHEST_TAG:project.yml" 2>/dev/null | sed -n 's/.*CURRENT_PROJECT_VERSION: "\(.*\)"/\1/p' | head -1)
  is_number "$TAG_BUILD" || fail "project.yml at $HIGHEST_TAG has no valid CURRENT_PROJECT_VERSION"
  [ "$TAG_BUILD" -le "$BASE_BUILD" ] || BASE_BUILD="$TAG_BUILD"
fi
if [ -z "$VERSION" ]; then
  VERSION="${BASE%.*}.$(( ${BASE##*.} + 1 ))"
fi
is_version "$VERSION" || fail "computed version '$VERSION' is not valid"

echo "version=$VERSION"
echo "build=$((BASE_BUILD + 1))"
