#!/usr/bin/env bash
# Builds dist/resonance_<version>_amd64.deb: the Flutter Linux app plus the backend
# frozen with PyInstaller (no system Python needed at runtime).
#
# Build requirements (Ubuntu/Debian): flutter, python3 (3.11+) with venv,
# clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev, dpkg-deb.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
VERSION="$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' "$ROOT/frontend/pubspec.yaml")"
WORK="$ROOT/build/deb"
PKG="$WORK/pkg"
OUT="$ROOT/dist/resonance_${VERSION}_amd64.deb"

rm -rf "$WORK" && mkdir -p "$PKG" "$ROOT/dist"

echo "==> Flutter app"
(cd "$ROOT/frontend" && flutter build linux --release)

echo "==> Backend (PyInstaller, clean venv so only runtime deps are bundled)"
python3 -m venv "$WORK/venv"
"$WORK/venv/bin/pip" install -q --upgrade pip
"$WORK/venv/bin/pip" install -q fastapi "uvicorn[standard]" sqlalchemy httpx pydantic yt-dlp pyinstaller
(cd "$ROOT/backend" && "$WORK/venv/bin/pyinstaller" --noconfirm --onedir --name resonance-backend \
    --distpath "$WORK/backend-dist" --workpath "$WORK/backend-build" --specpath "$WORK" \
    --collect-submodules uvicorn --collect-submodules yt_dlp run_server.py)

echo "==> Layout"
install -d "$PKG/opt/resonance" "$PKG/usr/bin" "$PKG/usr/share/applications" \
    "$PKG/usr/share/icons/hicolor/512x512/apps" "$PKG/DEBIAN"
cp -a "$ROOT/frontend/build/linux/x64/release/bundle" "$PKG/opt/resonance/app"
cp -a "$WORK/backend-dist/resonance-backend" "$PKG/opt/resonance/backend"
install -m 755 "$ROOT/packaging/linux/resonance.sh" "$PKG/usr/bin/resonance"
install -m 644 "$ROOT/packaging/linux/resonance.desktop" "$PKG/usr/share/applications/resonance.desktop"
install -m 644 "$ROOT/frontend/web/icons/Icon-512.png" "$PKG/usr/share/icons/hicolor/512x512/apps/resonance.png"

SIZE_KB="$(du -sk "$PKG" | cut -f1)"
cat > "$PKG/DEBIAN/control" <<CONTROL
Package: resonance
Version: $VERSION
Section: sound
Priority: optional
Architecture: amd64
Maintainer: Resonance <noreply@localhost>
Installed-Size: $SIZE_KB
Depends: libgtk-3-0t64 | libgtk-3-0, libmpv2, libc6 (>= 2.39)
Recommends: ffmpeg
Description: Personal music & podcast player
 Resonance streams music and podcasts for personal use, with downloads,
 playlists and local recommendations. A bundled local backend handles
 search and audio resolution; data lives in ~/.resonance.
CONTROL

dpkg-deb --root-owner-group --build "$PKG" "$OUT"
echo "Built $OUT"
