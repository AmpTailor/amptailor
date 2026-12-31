#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/guitar_bench.swift"
BIN="$DIR/guitar_bench"

swiftc -O \
  -framework Foundation \
  -framework Accelerate \
  -framework CoreAudio \
  -framework CoreMIDI \
  -framework AVFoundation \
  "$SRC" -o "$BIN"

chmod +x "$BIN"
echo "Built $BIN"
