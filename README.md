# sc-project

A workspace for multiple SuperCollider projects. Each project lives in its own
folder under `projects/` and is fully self-contained (its own `main.scd`,
`lib/`, `audio/`, `scripts/`, and `run.sh`).

## Layout

```
sc-project/
  projects/            # one folder per project
    grain-looper/
      main.scd
      lib/
      audio/           # *.wav, *.aiff, *.flac are gitignored
      scripts/
      run.sh
  templates/
    project-template/  # skeleton copied when scaffolding a new project
  shared/              # promote code here once 2+ projects reuse it
  scripts/
    new-project.sh     # scaffold a new project from the template
  run.sh               # dispatcher: list or launch a project
```

## Start a new project

```bash
./scripts/new-project.sh my-thing
./run.sh my-thing
```

## Run an existing project

```bash
./run.sh                    # list projects
./run.sh grain-looper       # launch the grain looper
./run.sh grain-looper -h    # extra args are forwarded to the project's run.sh
```

## Requirements

- SuperCollider (`sclang` on `PATH`, or it falls back to
  `/Applications/SuperCollider.app/Contents/MacOS/sclang`). You can also set
  `SCLANG=/path/to/sclang` to override.
