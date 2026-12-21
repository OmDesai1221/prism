#!/bin/bash
# Prism installer: builds Prism from source on your Mac and puts it in /Applications.
# Run from the cloned repo:  ./install.sh
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/Prism.swift"
[ -f "$SRC" ] || { echo "Prism.swift not found next to install.sh. Clone the repo first."; exit 1; }
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple's free Command Line Tools are needed once. A window will open: click Install, then run ./install.sh again."
  xcode-select --install || true
  exit 1
fi
WORK="$(mktemp -d)"
APP="$WORK/Prism.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
echo "==> Building Prism (about 30 seconds)…"
swiftc -O "$SRC" -o "$APP/Contents/MacOS/Prism" \
  -framework Cocoa -framework Carbon -framework Security -framework ServiceManagement \
  -framework AVFoundation -framework Speech
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
pkill -x Prism 2>/dev/null || true
rm -rf "/Applications/Prism.app"
cp -R "$APP" /Applications/
rm -rf "$WORK"
open "/Applications/Prism.app"
echo "==> Done. Prism is on your desktop. Shortcut: Control + Option + P"
