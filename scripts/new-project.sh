#!/usr/bin/env bash
# Scaffold a new SuperCollider project from templates/project-template/.
# Usage: ./scripts/new-project.sh <name>
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <name>" >&2
  exit 2
fi

NAME="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEMPLATE="$ROOT/templates/project-template"
DEST="$ROOT/projects/$NAME"

if [[ ! -d "$TEMPLATE" ]]; then
  echo "Template not found: $TEMPLATE" >&2
  exit 1
fi

if [[ -e "$DEST" ]]; then
  echo "Project already exists: $DEST" >&2
  exit 1
fi

cp -R "$TEMPLATE" "$DEST"
chmod +x "$DEST/run.sh"

echo "Created projects/$NAME"
echo "Run with: ./run.sh $NAME"
