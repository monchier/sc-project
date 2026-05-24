#!/usr/bin/env bash
# Convert AAC/m4a (and other formats Core Audio understands) to 16-bit WAV for Buffer.read.
# SuperCollider often cannot open m4a directly; this uses macOS afconvert.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
DEST="${ROOT}/audio/grain-input.wav"
DEFAULT_SRC="/Users/monchier/Music/Exported Music/Autumn Leaves 2:18:2026.aif"
SRC="${1:-$DEFAULT_SRC}"
mkdir -p "${ROOT}/audio"
if [[ ! -f "$SRC" ]]; then
  echo "Source not found: $SRC" >&2
  echo "Usage: $0 [/path/to/source.m4a]" >&2
  exit 1
fi
echo "Converting: $SRC"
echo "       --> $DEST"
afconvert -f WAVE -d LEI16 "$SRC" "$DEST"
echo "Done. Run ./run.sh (grainLooper loads audio/grain-input.wav by default)."
