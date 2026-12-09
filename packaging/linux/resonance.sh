#!/bin/sh
# Starts the local Resonance backend (unless one is already answering) and then the app.
# A backend started here is stopped again when the app window closes.
set -u
PORT="${RESONANCE_PORT:-8090}"
DATA="${RESONANCE_HOME:-$HOME/.resonance}"
mkdir -p "$DATA"

backend_up() {
    python3 - "$PORT" <<'PY' 2>/dev/null || curl -fs "http://127.0.0.1:$PORT/health" >/dev/null 2>&1
import sys, urllib.request
urllib.request.urlopen(f"http://127.0.0.1:{sys.argv[1]}/health", timeout=1)
PY
}

STARTED=""
if ! backend_up; then
    RESONANCE_PORT="$PORT" /opt/resonance/backend/resonance-backend >>"$DATA/backend.out" 2>&1 &
    STARTED=$!
    i=0
    while [ $i -lt 40 ] && ! backend_up; do sleep 0.25; i=$((i + 1)); done
fi

/opt/resonance/app/resonance "$@"
STATUS=$?
[ -n "$STARTED" ] && kill "$STARTED" 2>/dev/null
exit $STATUS
