#!/bin/bash
# Fails unless <dir> holds exactly the expected release files and each .sha256 matches its file.
set -euo pipefail

fail() { echo "check-release-files.sh: $*" >&2; exit 1; }

ONLY=""
if [ "${1:-}" = "--only" ]; then
  [ $# -ge 2 ] || fail "usage: check-release-files.sh [--only mac|windows] <dir> <version>"
  ONLY="$2"
  shift 2
fi
[ $# -eq 2 ] || fail "usage: check-release-files.sh [--only mac|windows] <dir> <version>"
DIR="$1"
VERSION="$2"
[ -d "$DIR" ] || fail "$DIR is not a directory"

case "$ONLY" in
  "") EXPECTED="gas-$VERSION.dmg gas-$VERSION.pkg gas-$VERSION.pkg.sha256 gas-$VERSION-windows-x64.exe gas-$VERSION-windows-x64.exe.sha256" ;;
  mac) EXPECTED="gas-$VERSION.dmg gas-$VERSION.pkg gas-$VERSION.pkg.sha256" ;;
  windows) EXPECTED="gas-$VERSION-windows-x64.exe gas-$VERSION-windows-x64.exe.sha256" ;;
  *) fail "--only takes mac or windows" ;;
esac

if command -v shasum >/dev/null 2>&1; then
  hash_of() { shasum -a 256 "$1" | cut -d' ' -f1; }
else
  hash_of() { sha256sum "$1" | cut -d' ' -f1; }
fi

for NAME in $EXPECTED; do
  [ -f "$DIR/$NAME" ] || fail "missing $NAME"
done

for FOUND in "$DIR"/* "$DIR"/.[!.]*; do
  [ -e "$FOUND" ] || continue
  BASE=$(basename "$FOUND")
  case " $EXPECTED " in
    *" $BASE "*) ;;
    *) fail "unexpected file $BASE" ;;
  esac
done

for NAME in $EXPECTED; do
  case "$NAME" in
    *.sha256)
      TARGET="${NAME%.sha256}"
      LINE=$(head -1 "$DIR/$NAME")
      WANT_HASH="${LINE%% *}"
      WANT_NAME="${LINE##* }"
      WANT_NAME="${WANT_NAME#\*}"
      [ "$WANT_NAME" = "$TARGET" ] || fail "$NAME names $WANT_NAME, not $TARGET"
      [ "$(hash_of "$DIR/$TARGET")" = "$WANT_HASH" ] || fail "$TARGET does not match $NAME"
      ;;
  esac
done
