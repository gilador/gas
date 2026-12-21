#!/bin/bash
set -euo pipefail

fail() { echo "next-version.sh: $*" >&2; exit 1; }

[ $# -le 1 ] || fail "usage: next-version.sh [version]"
VERSION="${1:-}"
if [ -n "$VERSION" ]; then
  echo "$VERSION" | grep -Eq '^[0-9]+(\.[0-9]+){1,3}$' || fail "version must look like 1.0.42, got '$VERSION'"
fi

cd "${GAS_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"

CURRENT=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml | head -1)
BUILD=$(sed -n 's/.*CURRENT_PROJECT_VERSION: "\(.*\)"/\1/p' project.yml | head -1)
[ -n "$CURRENT" ] && [ -n "$BUILD" ] || fail "project.yml has no version lines"
BASE="$CURRENT"
BASE_BUILD="$BUILD"

HIGHEST_TAG=$(git tag -l 'v[0-9]*' --sort=-v:refname | head -1)
if [ -n "$HIGHEST_TAG" ] && [ "${HIGHEST_TAG#v}" != "$CURRENT" ] && [ "$(printf '%s\n%s\n' "${HIGHEST_TAG#v}" "$CURRENT" | sort -V | tail -1)" = "${HIGHEST_TAG#v}" ]; then
  BASE="${HIGHEST_TAG#v}"
  TAG_BUILD=$(git show "$HIGHEST_TAG:project.yml" 2>/dev/null | sed -n 's/.*CURRENT_PROJECT_VERSION: "\(.*\)"/\1/p' | head -1)
  [ -z "$TAG_BUILD" ] || [ "$TAG_BUILD" -le "$BASE_BUILD" ] || BASE_BUILD="$TAG_BUILD"
fi
[ -n "$VERSION" ] || VERSION="${BASE%.*}.$(( ${BASE##*.} + 1 ))"

echo "version=$VERSION"
echo "build=$((BASE_BUILD + 1))"
