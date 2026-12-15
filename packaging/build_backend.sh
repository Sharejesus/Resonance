#!/usr/bin/env bash
# Freezes the backend with PyInstaller from a clean venv (only runtime deps bundled).
# Usage: build_backend.sh <work-dir>  ->  <work-dir>/backend-dist/resonance-backend/
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$1"
PY="${PYTHON:-python3}"
mkdir -p "$WORK"
"$PY" -m venv "$WORK/venv"
VPY="$WORK/venv/bin/python"
"$VPY" -m pip install -q --upgrade pip
"$VPY" -m pip install -q fastapi "uvicorn[standard]" sqlalchemy httpx cryptography pydantic yt-dlp mutagen pyinstaller
cd "$ROOT/backend"
"$VPY" -m PyInstaller --noconfirm --onedir --name resonance-backend \
    --distpath "$WORK/backend-dist" --workpath "$WORK/backend-build" --specpath "$WORK" \
    --collect-submodules uvicorn --collect-submodules yt_dlp run_server.py
