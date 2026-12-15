#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"
case "${1:-}" in
  ""|--install) ;;
  *) echo "Usage: $0 [--install]" >&2; exit 2 ;;
esac
TARGET="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Resources/Info.plist)"
export MACOSX_DEPLOYMENT_TARGET="$TARGET"
./scripts/build-bridge.sh "$ROOT_DIR/.build/bridge"
swift build -c release --product KuLyric
BIN_PATH="$(swift build -c release --show-bin-path)/KuLyric"

verify() {
  local app="$1" binary minimum
  codesign --verify --deep --strict "$app" || return 1
  [[ "$(lipo -archs "$app/Contents/MacOS/KuLyric")" == "$(lipo -archs "$app/Contents/Resources/libKuLyricMRBridge.dylib")" ]] || return 1
  for binary in "$app/Contents/MacOS/KuLyric" "$app/Contents/Resources/libKuLyricMRBridge.dylib"; do
    minimum="$(otool -l "$binary" | awk '$1 == "minos" { print $2 }')" || return 1
    if [[ "$minimum" != "$TARGET" ]]; then
      echo "Deployment target mismatch: $binary ($minimum, expected $TARGET)" >&2
      return 1
    fi
  done
}

# Stage on the destination volume. Keep the previous installation until verification succeeds.
replace_bundle() {
  local stage="$1" dest="$2" previous
  previous="$(dirname "$stage")/previous.app.backup"
  verify "$stage"
  if [[ -e "$dest" ]]; then
    [[ -d "$dest" && ! -L "$dest" && "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dest/Contents/Info.plist")" == com.asgard.kulyric ]] || return 1
    mv "$dest" "$previous"
  fi
  if ! mv "$stage" "$dest" || ! verify "$dest"; then
    if [[ -e "$dest" ]]; then mv "$dest" "$stage"; fi
    if [[ -e "$previous" ]]; then mv "$previous" "$dest"; fi
    return 1
  fi
  if [[ -d "$previous" ]]; then
    echo "Previous bundle retained: $previous"
  else
    rmdir "$(dirname "$stage")"
  fi
}

mkdir -p dist
APP="$(mktemp -d "$ROOT_DIR/dist/.stage.XXXXXXXX")/KuLyric.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_PATH" "$APP/Contents/MacOS/KuLyric"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns .build/bridge/libKuLyricMRBridge.dylib "$APP/Contents/Resources/"
codesign --force --deep --sign - "$APP"
replace_bundle "$APP" "$ROOT_DIR/dist/KuLyric.app"
du -sh dist/KuLyric.app
if [[ "${1:-}" == --install ]]; then
  STAGE="$(mktemp -d /Applications/.KuLyric.XXXXXXXX)/KuLyric.app"
  ditto dist/KuLyric.app "$STAGE"
  replace_bundle "$STAGE" /Applications/KuLyric.app
fi
