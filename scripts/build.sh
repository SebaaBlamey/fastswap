#!/bin/bash
# Builds build/FastSwap.app. Signs with the local "FastSwap Dev" certificate so
# the Accessibility grant survives rebuilds. If that identity is missing, create
# it first (see README / the setup commands in the conversation).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/FastSwap"
APP="build/FastSwap.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/FastSwap"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/FastSwap.icns "$APP/Contents/Resources/FastSwap.icns"
if security find-identity -v -p codesigning | grep -q "FastSwap Dev"; then
  codesign --force --sign "FastSwap Dev" "$APP"
else
  codesign --force --sign - "$APP"
fi

echo "$APP"
