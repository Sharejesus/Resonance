#!/usr/bin/env bash
# Builds dist/Resonance-<version>-macos-<arch>.dmg (run on macOS with Flutter + Xcode).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
VERSION="$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' "$ROOT/frontend/pubspec.yaml")"
ARCH="$(uname -m)"
WORK="$ROOT/build/macos-pkg"
OUT="$ROOT/dist/Resonance-${VERSION}-macos-${ARCH}.dmg"
rm -rf "$WORK" && mkdir -p "$WORK/dmg" "$ROOT/dist"

(cd "$ROOT/frontend" && flutter build macos --release)
"$ROOT/packaging/build_backend.sh" "$WORK"

APP="$WORK/dmg/Resonance.app"
cp -R "$ROOT/frontend/build/macos/Build/Products/Release/Resonance.app" "$APP"
mkdir -p "$APP/Contents/Resources/backend"
cp -R "$WORK/backend-dist/resonance-backend/." "$APP/Contents/Resources/backend/"
# Not notarised: ad-hoc sign so Apple Silicon will run the bundled binaries at all.
codesign --force --deep --sign - "$APP"
ln -s /Applications "$WORK/dmg/Applications"
hdiutil create -volname Resonance -srcfolder "$WORK/dmg" -ov -format UDZO "$OUT"
echo "Built $OUT"
