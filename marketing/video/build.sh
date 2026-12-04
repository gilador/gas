#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p out
for name in square wide; do
  node render.mjs "$name"
  swift encode.swift "out/frames-$name" "out/gas-$name.mp4" 30
done
