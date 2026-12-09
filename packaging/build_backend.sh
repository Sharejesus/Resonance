#!/usr/bin/env bash
# Freezes the backend with PyInstaller from a clean venv (only runtime deps bundled).
# Usage: build_backend.sh <work-dir>  ->  <work-dir>/backend-dist/resonance-backend/
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$1"
PY="${PYTHON:-python3}"
mkdir -p "$WORK"
"$PY" -m venv "$WORK/venv"
if [ -x "$WORK/venv/Scripts/python.exe" ]; then VPY="$WORK/venv/Scripts/python.exe"; else VPY="$WORK/venv/bin/python"; fi
"$VPY" -m pip install -q --upgrade pip
"$VPY" -m pip install -q fastapi "uvicorn[standard]" sqlalchemy httpx cryptography pydantic yt-dlp pyinstaller
# `${EXTRA[@]+...}` below: macOS bash 3.2 treats an empty array as unset under `set -u`.
EXTRA=()
# Windows: no console window for the background server (yt-dlp children get
# CREATE_NO_WINDOW in yt_dlp_service.py for the same reason).
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) EXTRA+=(--noconsole) ;; esac
cd "$ROOT/backend"
"$VPY" -m PyInstaller --noconfirm --onedir --name resonance-backend ${EXTRA[@]+"${EXTRA[@]}"} \
    --distpath "$WORK/backend-dist" --workpath "$WORK/backend-build" --specpath "$WORK" \
    --collect-submodules uvicorn --collect-submodules yt_dlp run_server.py
# The installable web app (PWA): the backend serves it at http://127.0.0.1:8090/.
(cd "$ROOT/frontend" && flutter build web --release)
rm -rf "$WORK/backend-dist/resonance-backend/web"
cp -R "$ROOT/frontend/build/web" "$WORK/backend-dist/resonance-backend/web"
find "$WORK/backend-dist/resonance-backend/web" -name "*.map" -delete
