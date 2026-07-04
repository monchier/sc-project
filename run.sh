#!/usr/bin/env bash
# Workspace dispatcher.
#   ./run.sh                    -> list projects in projects/
#   ./run.sh <name> [args...]   -> exec projects/<name>/run.sh [args...]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
PROJECTS_DIR="$ROOT/projects"

list_projects() {
  echo "Available projects:"
  if [[ ! -d "$PROJECTS_DIR" ]]; then
    echo "  (none — projects/ does not exist)"
    return
  fi
  local found=0
  for dir in "$PROJECTS_DIR"/*/; do
    [[ -d "$dir" ]] || continue
    found=1
    echo "  - $(basename "$dir")"
  done
  if [[ $found -eq 0 ]]; then
    echo "  (none — create one with ./scripts/new-project.sh <name>)"
  fi
}

if [[ $# -eq 0 ]]; then
  list_projects
  echo
  echo "Usage: $0 <project-name> [args...]"
  exit 0
fi

NAME="$1"
shift
PROJECT_RUN="$PROJECTS_DIR/$NAME/run.sh"

if [[ ! -x "$PROJECT_RUN" ]]; then
  echo "No runnable project at $PROJECT_RUN" >&2
  echo >&2
  list_projects >&2
  exit 1
fi

exec "$PROJECT_RUN" "$@"
