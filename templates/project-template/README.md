# Project Template

Skeleton for a new SuperCollider project in this workspace. Copy via
`./scripts/new-project.sh <name>` from the repo root.

## Layout

- `main.scd` — entry point. Boots the server, plays a confirmation beep, then loads every `.scd` file in `lib/`.
- `lib/` — your project-specific SuperCollider code. Files are loaded in alphabetical order.
- `audio/` — audio assets. Large files (`*.wav`, `*.aiff`, `*.flac`) are gitignored by default.
- `scripts/` — helper shell scripts (audio prep, exports, etc.).
- `run.sh` — launches `main.scd` with `sclang`.

## Run

From the repo root:

```bash
./run.sh <this-project-name>
```

Or directly:

```bash
./projects/<this-project-name>/run.sh
```
