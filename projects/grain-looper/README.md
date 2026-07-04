# grain-looper

A SuperCollider grain looper / live granular sampler. Boots `scsynth`, plays a
short confirmation beep, then loads the granular engine and OSC controls.

## Run

From the repo root:

```bash
./run.sh grain-looper
```

Or directly:

```bash
./projects/grain-looper/run.sh
```

Press Ctrl+C to quit.

## Layout

- `main.scd` — entry point. Boots the server, then loads everything in `lib/`.
- `lib/grainLooper.scd` — granular synthesis engine.
- `lib/oscControls.scd` — OSC parameter bindings.
- `lib/remoteFromIDE.scd` — load this in the SuperCollider IDE to evaluate code
  against the CLI-launched server (see the OSC port logged on boot).
- `audio/grain-input.wav` — source audio (gitignored; regenerate with
  `scripts/prepare-grain-audio.sh`).
- `scripts/prepare-grain-audio.sh` — helper to (re)build `audio/grain-input.wav`.

## Notes

`main.scd` pins output to `MacBook Air Speakers` to avoid Bluetooth /
external-device surprises on macOS. Edit or comment out
`s.options.outDevice = "MacBook Air Speakers";` to follow the system default.
