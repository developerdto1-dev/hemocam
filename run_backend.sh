#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
PY="$ROOT/.venv/bin/python"
if [ ! -x "$PY" ]; then PY="python3"; fi
export DLC_BACKEND_HOST="${DLC_BACKEND_HOST:-127.0.0.1}"
export DLC_BACKEND_PORT="${DLC_BACKEND_PORT:-8765}"
echo "Starting HeimaoCam backend (Python engine, Flutter/web UI)..."
echo "Open UI: http://$DLC_BACKEND_HOST:$DLC_BACKEND_PORT/"
exec "$PY" backend_server.py
