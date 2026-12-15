#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-$ROOT_DIR/.build/bridge}"
mkdir -p "$OUT_DIR"

export MACOSX_DEPLOYMENT_TARGET="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$ROOT_DIR/Resources/Info.plist")"
clang -mmacosx-version-min="$MACOSX_DEPLOYMENT_TARGET" -shared -O2 -fobjc-arc -fvisibility=hidden \
  -framework Foundation \
  -install_name "@rpath/libKuLyricMRBridge.dylib" \
  "$ROOT_DIR/Bridge/mr_bridge.m" \
  -o "$OUT_DIR/libKuLyricMRBridge.dylib"

echo "Built $OUT_DIR/libKuLyricMRBridge.dylib"
