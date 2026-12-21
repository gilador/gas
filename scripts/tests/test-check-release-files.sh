#!/bin/bash

CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/check-release-files.sh"

make_files() {
  DIR=$(mktemp -d "$TEST_TMP/dist.XXXXXX")
  printf 'dmg' > "$DIR/gas-1.0.42.dmg"
  printf 'pkg' > "$DIR/gas-1.0.42.pkg"
  printf 'exe' > "$DIR/gas-1.0.42-windows-x64.exe"
  (cd "$DIR" && shasum -a 256 gas-1.0.42.pkg > gas-1.0.42.pkg.sha256 \
    && shasum -a 256 gas-1.0.42-windows-x64.exe > gas-1.0.42-windows-x64.exe.sha256)
}

test_accepts_the_five_files() {
  make_files
  "$CHECK" "$DIR" 1.0.42
}

test_refuses_a_missing_file() {
  make_files
  rm "$DIR/gas-1.0.42-windows-x64.exe.sha256"
  assert_fails "$CHECK" "$DIR" 1.0.42
  assert_contains "$LAST_ERR" "gas-1.0.42-windows-x64.exe.sha256"
}

test_refuses_an_extra_file() {
  make_files
  printf 'x' > "$DIR/notes.txt"
  assert_fails "$CHECK" "$DIR" 1.0.42
  assert_contains "$LAST_ERR" "notes.txt"
}

test_refuses_a_bad_checksum() {
  make_files
  printf 'other' > "$DIR/other"
  (cd "$DIR" && shasum -a 256 other | sed 's/other$/gas-1.0.42.pkg/' > gas-1.0.42.pkg.sha256 && rm other)
  assert_fails "$CHECK" "$DIR" 1.0.42
  assert_contains "$LAST_ERR" "gas-1.0.42.pkg"
}

test_refuses_a_sha256_naming_another_file() {
  make_files
  sed 's/gas-1.0.42-windows-x64.exe/gas-1.0.41-windows-x64.exe/' "$DIR/gas-1.0.42-windows-x64.exe.sha256" > "$DIR/tmp"
  mv "$DIR/tmp" "$DIR/gas-1.0.42-windows-x64.exe.sha256"
  assert_fails "$CHECK" "$DIR" 1.0.42
  assert_contains "$LAST_ERR" "gas-1.0.41-windows-x64.exe"
}

test_only_windows_accepts_two_files() {
  make_files
  rm "$DIR/gas-1.0.42.dmg" "$DIR/gas-1.0.42.pkg" "$DIR/gas-1.0.42.pkg.sha256"
  "$CHECK" --only windows "$DIR" 1.0.42
}

test_only_mac_refuses_windows_files() {
  make_files
  assert_fails "$CHECK" --only mac "$DIR" 1.0.42
  assert_contains "$LAST_ERR" "gas-1.0.42-windows-x64.exe"
}
