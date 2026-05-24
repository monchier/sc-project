#!/usr/bin/env bash
# Run the grain looper entry point. Add sclang to PATH, or we fall back to the macOS app bundle.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
SCLANG="${SCLANG:-}"
if [[ -z "$SCLANG" ]] && command -v sclang >/dev/null 2>&1; then
  SCLANG="$(command -v sclang)"
elif [[ -z "$SCLANG" && -x "/Applications/SuperCollider.app/Contents/MacOS/sclang" ]]; then
  SCLANG="/Applications/SuperCollider.app/Contents/MacOS/sclang"
fi
if [[ -z "$SCLANG" || ! -x "$SCLANG" ]]; then
  echo "sclang not found. Install SuperCollider or set SCLANG=/path/to/sclang" >&2
  exit 1
fi
exec "$SCLANG" "$ROOT/main.scd"
