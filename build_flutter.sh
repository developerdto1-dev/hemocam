#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT/flutter_app"

# Ensure locally-installed build tools (e.g. ninja via pip --user) are on PATH.
export PATH="$HOME/.local/bin:$PATH"

# Prevent Flutter's Azure metadata probe from hanging in some environments.
export BOT=false
export FLUTTER_SUPPRESS_ANALYTICS=true
export PUB_DISABLE_ANALYTICS=true

# Locate the Flutter SDK.
FLUTTER_BIN="${FLUTTER_BIN:-$HOME/flutter/bin/flutter}"
if [ ! -x "$FLUTTER_BIN" ]; then
  FLUTTER_BIN="$(command -v flutter || true)"
fi
if [ -z "$FLUTTER_BIN" ] || [ ! -x "$FLUTTER_BIN" ]; then
  echo "Flutter SDK not found. Set FLUTTER_BIN to the flutter binary." >&2
  exit 1
fi

echo "Using Flutter: $FLUTTER_BIN"
"$FLUTTER_BIN" pub get
"$FLUTTER_BIN" analyze
"$FLUTTER_BIN" test
"$FLUTTER_BIN" build linux --release
echo ""
echo "Build complete: $ROOT/flutter_app/build/linux/x64/release/bundle/heimaocam"
