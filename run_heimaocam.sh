#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

export PATH="$HOME/.local/bin:$PATH"
export BOT=false
export FLUTTER_SUPPRESS_ANALYTICS=true
export PUB_DISABLE_ANALYTICS=true

BUNDLE="$ROOT/flutter_app/build/linux/x64/release/bundle/heimaocam"
FLUTTER="${FLUTTER_BIN:-$HOME/flutter/bin/flutter}"
PY="$ROOT/.venv/bin/python"
if [ ! -x "$PY" ]; then PY=python3; fi

# Start the Python engine backend (supervised) if it is not already listening.
BACKEND_URL="http://${DLC_BACKEND_HOST:-127.0.0.1}:${DLC_BACKEND_PORT:-8765}/health"
if ! curl -fsS --max-time 1 "$BACKEND_URL" >/dev/null 2>&1; then
  echo "Starting HeimaoCam backend..."
  (
    while true; do
      "$PY" "$ROOT/backend_server.py" >> /tmp/heimaocam_backend.log 2>&1 || true
      # If the backend exits (e.g. camera driver crash), wait briefly and restart.
      sleep 1
      if curl -fsS --max-time 1 "$BACKEND_URL" >/dev/null 2>&1; then
        break
      fi
    done
  ) &
  for _ in $(seq 1 40); do
    if curl -fsS --max-time 1 "$BACKEND_URL" >/dev/null 2>&1; then
      break
    fi
    sleep 0.3
  done
fi

if [ -x "$BUNDLE" ]; then
  echo "Launching HeimaoCam desktop app..."
  exec "$BUNDLE" "$@"
fi

if [ -x "$FLUTTER" ]; then
  echo "Built bundle not found, launching via flutter run..."
  cd "$ROOT/flutter_app"
  exec "$FLUTTER" run -d linux "$@"
fi

echo "Neither built app ($BUNDLE) nor Flutter SDK ($FLUTTER) found." >&2
echo "Run ./build_flutter.sh first." >&2
exit 1
