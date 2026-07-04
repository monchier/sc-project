# feedback

A SuperCollider playground for randomly-generated feedback graphs of resonant
bandpass filters, mixers, and multipliers.

## Run

From the repo root:

```bash
./run.sh feedback
```

You should hear a short 440 Hz beep (output check), then a slowly evolving
resonant texture produced by a freshly generated random topology. The exact
nodes and edges are printed on boot.

Press Ctrl+C to quit.

### Audio output device

The project tries to auto-pin its output to an external audio interface.
The current preferred list in `main.scd` is just `["UltraLite-mk5"]` — if
that device is connected, scsynth opens it; otherwise scsynth falls back to
the macOS system default.

You can override on the command line:

```bash
FB_OUT_DEVICE="MacBook Air Speakers" ./run.sh feedback
FB_OUT_DEVICE="Audioengine B1"       ./run.sh feedback
```

Troubleshooting / inspection helpers (under `projects/feedback/scripts/`):

- `list-audio-devices.scd` — print every input/output device CoreAudio
  knows about (run with `sclang` directly).
- `diag-device-boot.scd` — boot scsynth on the auto-pinned device and play
  a 1 s L=440Hz / R=660Hz test tone.
- `diag-audio.scd` — boot, build a minimal `noise → f1 → outL/R` chain
  with the live SynthDefs, measure peak / RMS for 2.5 s, and report
  whether audio is flowing.
- `diag-fm.scd` — boot, generate a small random grid that exercises the
  linear-FM topology, count audio vs FM edges, and measure peak / RMS
  for 2.5 s so regressions in the FM path are easy to catch.

## Graph model

The topology is a directed graph with three internal node types plus a single
external noise source and two stereo sinks.

| Node type    | Inputs        | Output | Notes                                                    |
|--------------|---------------|--------|----------------------------------------------------------|
| `\filter`    | 1 audio + N FM| 1      | Resonant bandpass cascade. LFOs on `freq`, `rq`, `slope`, `fold`, `fmIndex`. Audio-rate linear FM via the FM port. |
| `\mixer`     | 1..16         | 1      | Sums all incoming edges (each edge carries its own gain).|
| `\mult`      | 2..8          | 1      | Product of inputs (tanh-clipped). Ring-mod / cross-mod.  |
| `\noise`     | 0             | 1      | Built-in PinkNoise source (always present).              |
| `\outL/outR` | 1..N          | sink   | Stereo master inputs; additively mixed.                  |

Edges are first-class `\fbEdge` synths: every arrow in the graph is its own
running synth that owns the per-edge gain (and optionally an LFO on that
gain). The format is `[srcId, dstId, gain]` or, with edge options,
`[srcId, dstId, gain, (gainLfoRate: ..., gainLfoDepth: ..., gainLfoShape: ..., port: \audio|\fm)]`.
The 3-tuple form is always valid and is equivalent to no options.

The `port` key selects which input on the destination filter the edge feeds
into:

- `\audio` (default) — normal signal path; sums into the filter's audio
  input bus.
- `\fm` — audio-rate linear FM; sums into the filter's FM input bus, which
  is then scaled by the filter's `fmIndex` (Hz) and added linearly to the
  carrier frequency. Only valid when the destination is a filter; rejected
  at build time otherwise.

The system uses `InFeedback` for every edge read, so any topology (including
cycles across all three node types) is legal at a 1-block (~1.3 ms @ 48 kHz)
delay per internal hop.

### Edge gain LFO

| key             | meaning                                              | default |
|-----------------|------------------------------------------------------|---------|
| edge `gain`     | base gain on the edge (smoothed with 50 ms lag)      | required|
| `\gainLfoRate`  | LFO rate in Hz                                       | 0.1     |
| `\gainLfoDepth` | LFO depth, added to gain each cycle                  | 0       |
| `\gainLfoShape` | 0=sin, 1=tri, 2=saw, 3=pulse, 4=smooth noise, 5=S&H  | 0       |
| `\gainBaseline` | macro: additive baseline on `gain` (per-port macro)  | 0       |
| `\gainSpread`   | macro: scales deviation from `gainMean`              | 1       |
| `\gainMean`     | port-wide mean (audio or FM), snapshot at `~makeGrid`| 0       |

Effective gain is

```
gainEff = (gainMean + gainBaseline) + (gain - gainMean) * gainSpread
g       = (gainEff + lfo * gainLfoDepth * lfoDepthScale).clip(-3, 3)
```

`lfoDepthScale` and `lfoRateScale` are the same global macros that drive
the filter LFOs. Negative gain = phase inversion, which is allowed and
can produce interesting partial cancellations at mixer / sink inputs
that have multiple sources. Audio and FM edges have **separate**
`gainMean` snapshots and **separate** baseline/spread macro sliders so
they can be sculpted independently from the macro panel.

### Filter parameters

| key             | meaning                                           | default |
|-----------------|---------------------------------------------------|---------|
| `\freq`         | center frequency (Hz)                             | 440     |
| `\rq`           | reciprocal of Q (smaller = more resonant)         | 0.1     |
| `\slope`        | cascade depth, 1..4 (steeper skirts/narrower)     | 1       |
| `\amp`          | in-loop gain pre-saturation                       | 0.7     |
| `\fold`         | sine-wavefolder index 0..5 (0=clean, higher=fold) | 0       |
| `\fmIndex`      | linear-FM modulation index in Hz (scales FM bus)  | 0       |
| `\freqLfoRate`  | LFO rate for freq (Hz)                            | 0.1     |
| `\freqLfoDepth` | LFO depth in octaves (1 = +/- 1 oct)              | 0       |
| `\freqLfoShape` | 0=sin, 1=tri, 2=saw, 3=pulse, 4=smooth-noise, 5=S&H | 0   |
| `\rqLfoRate/Depth/Shape`        | LFO on rq (depth in rq units)            | 0       |
| `\slopeLfoRate/Depth/Shape`     | LFO on slope (depth around base)         | 0       |
| `\foldLfoRate/Depth/Shape`      | LFO on fold (depth in fold units)        | 0       |
| `\fmIndexLfoRate/Depth/Shape`   | LFO on fmIndex (depth in Hz)             | 0       |
| `\lfoRateScale`  | macro × on every LFO rate on this filter          | 1       |
| `\lfoDepthScale` | macro × on every LFO depth on this filter         | 1       |
| `\freqBaseline`  | macro × on the grid `freqMean` (log)              | 1       |
| `\freqSpread`    | macro exponent on `(freq/freqMean)` (log)         | 1       |
| `\rqBaseline`    | macro × on `rqMean` (log)                         | 1       |
| `\rqSpread`      | macro exponent on `(rq/rqMean)` (log)             | 1       |
| `\slopeBaseline` | macro offset added to `slopeMean` (linear)        | 0       |
| `\slopeSpread`   | macro × on `(slope - slopeMean)` (linear)         | 1       |
| `\foldBaseline`  | macro offset added to `foldMean` (linear)         | 0       |
| `\foldSpread`    | macro × on `(fold - foldMean)` (linear)           | 1       |
| `\fmIndexBaseline` | macro offset (Hz) added to `fmIndexMean`        | 0       |
| `\fmIndexSpread`   | macro × on `(fmIndex - fmIndexMean)`            | 1       |
| `\fmIndexScale`  | master FM on/off (0 = silent)                     | 0       |
| `\freqMean`, `\rqMean`, `\slopeMean`, `\foldMean`, `\fmIndexMean` | grid-wide means, snapshot at `~makeGrid` | 440 / 0.1 / 1 / 0 / 0 |

### Wavefolder (per filter)

After the filter cascade, the signal is bounded by `tanh()` and then
sine-wavefolded: `sin(preFold * (1 + fold*4) * pi/2)`.

- `fold = 0` is effectively a smooth soft-clip (one quarter-cycle of sine).
- Each unit of `fold` adds four more quarter-cycles, so `fold = 5` runs
  ~21 quarter-cycles, generating dense odd harmonics — classic Buchla /
  West Coast wavefolding character.
- Output stays bounded to ±1 by construction (it's a sine), so loop
  stability is unaffected and the master safety chain is unchanged.
- Modulate via `\foldLfoRate/Depth/Shape` like the other parameters.

### Audio-rate linear FM (per filter)

Every filter has a second input port for *linear* audio-rate frequency
modulation. The filter's modulated carrier frequency is:

```
fMod = freq * 2^(freqLfo * freqLfoDepth)   // existing exponential LFO (octaves)
     + fmInput * fmIndex                   // linear FM contribution (Hz)
```

clipped to `[20 Hz, 18 kHz]`. The exponential LFO term and the linear-FM
term coexist: control-rate LFOs handle slow octave-shifts, audio-rate FM
adds sidebands.

- `fmInput` is whatever the `\port: \fm` edges into this filter sum to on
  the filter's FM bus. With no FM edges feeding it, `fmInput = 0` and FM
  is silent regardless of `fmIndex`.
- `fmIndex` is in **Hz** and represents the peak Hz deviation for an FM
  input swing of ±1. Useful range: 20..1000 Hz; the UI slider goes 0..2000.
- Each FM edge is a regular `\fbEdge` synth, so it has its own
  (LFO-modulatable) gain. Multiple FM edges into the same filter sum
  additively before being scaled by `fmIndex`.
- `\fmIndexLfoRate/Depth/Shape` modulate the FM index itself at LFO rates,
  giving slow "FM swells" between dry and modulated regions. Depth is in
  Hz (units of `fmIndex`).
- `~randomGrid` wires every filter with 1..2 FM edges from a pool of
  other filters, mixers, and noise. Use `~grid.edgeRecords` to inspect or
  rewire them live.

## Random topology generator

`~randomGrid.(numFilters, numMixers, numMults, seed)` returns a `(nodes:, edges:)`
spec without starting anything. Defaults: 6 filters, 2 mixers, 0 multipliers
(see "Why no multipliers by default" below).

```supercollider
~fbSpec = ~randomGrid.(numFilters: 8, numMixers: 3, numMults: 2, seed: 42);
~printGrid.(~fbSpec);
~makeGrid.(~fbSpec[\nodes], ~fbSpec[\edges]);
```

- If you don't pass `seed`, the scene file uses the current Unix time so
  every launch is different. Set `~fbSeed` in the IDE before this file loads
  (or edit `lib/20-scene.scd`) to lock a particular generation.
- Generator constraints: filters get 1..N incoming audio edges (the random
  generator always gives exactly 1, the ring generator gives 1–2); mixers
  and multipliers get 2..4; outL/outR each get 1..3 sources from the pool
  of filters + mixers (multipliers are excluded from sinks). The first
  filter is always wired directly to noise so the grid is never silent.
- Boot frequency range: random filter freqs are drawn from a base of
  `40..85 Hz` × harmonic ratios in `[1, 1.25, 1.5, 2, 2.5, 3, 4]`, so the
  geometric mean lands around C2..D3 (≈ 65..150 Hz). Use the **freq level**
  slider in the macro panel to transpose the whole grid up/down without
  changing the generator.

### Why no multipliers by default

A multiplier outputs the product of its inputs. If any input is silent
(typical for a not-yet-excited filter in a fresh feedback graph), the product
is zero, and the multiplier kills its whole downstream subgraph. They make
great ring-mod when both inputs are healthy signals, so they're still
available — just opt in with `numMults: 1+` once you've tuned the rest.

## Ring topology generator

`~ringGrid.(numFilters, includeNoise, includeFm, seed)` builds a strict
**cyclic ring** of filters: `f1 -> f2 -> f3 -> ... -> fN -> f1`. Each
filter feeds exactly one downstream neighbour, and the loop closes from
the last back to the first. The result is one big feedback loop with
every filter (and its wavefolder + tanh saturation) in series.

```supercollider
~fbSpec = ~ringGrid.(numFilters: 6, seed: 42);
~printGrid.(~fbSpec);
~makeGrid.(~fbSpec[\nodes], ~fbSpec[\edges]);

// More filters, FM topology on top, no noise (pure self-oscillation
// attempt -- only works when the loop gain is > 1, e.g. with a tall
// fold baseline).
~fbSpec = ~ringGrid.(numFilters: 10, includeFm: true, includeNoise: false, seed: 7);
~makeGrid.(~fbSpec[\nodes], ~fbSpec[\edges]);
```

- Per-filter parameters and LFO assignments use the same random draws
  as `~randomGrid`, so the ring sounds tonally consistent with the
  random grid (C2-ish freqs, occasional fold/LFO sprinkles, fmIndex
  60..400 Hz).
- **Stereo: interleaved taps.** `outL` is fed by the odd-indexed
  filters (`f1, f3, f5, ...`), `outR` by the even-indexed
  (`f2, f4, f6, ...`). Each tap is at a different "phase position"
  around the ring, so both channels see a balanced sum of "fresh"
  (closer to the noise injection) and "matured" (deeper into the loop)
  energy. Without this, single-tap stereo on a noise-fed ring sounds
  off-balance because the filter nearest the noise has very different
  amplitude from filters several cascade stages later.
- **FM is opt-in.** `includeFm: true` adds one random FM edge to each
  filter (source from another filter or noise). The UI's `rebuild: ring`
  button uses `includeFm: false` so the topology starts as a clean
  cycle; raise the **FM amount** master slider and/or call
  `~ringGrid.(includeFm: true)` from the REPL to add audio-rate FM.

### Do we need the noise?

`includeNoise: true` (the default) adds a `\noise -> f1` audio edge
with gain ~0.3. It's there because:

- A **linear** ring of bandpass filters has loop gain per pass equal to
  the product of per-edge gains: `(0.6)^N ≈ 0.047` for N=6. Well below
  unity, so any startup transient (numerical noise, biquad init) decays
  to silence in milliseconds. Without an excitation source the ring
  is *guaranteed silent*; the diagnostic `scripts/diag-ring.scd`
  verifies this with `includeNoise: false`.
- A **nonlinear** ring (with the wavefolder enabled — `foldGain = 1 +
  fold × 4`, so `fold = 0.5` gives 3× per stage, `fold = 2` gives 9×)
  can have loop gain > 1 and self-oscillate from numerical noise alone.
  But this is sensitive to initial conditions, may take seconds to
  "wake up", and isn't reliable for music.
- Continuous low-gain noise is the safest middle ground: it
  continuously kicks the resonant cycle without dominating the timbre,
  and it lets the resonant filters do their work even at fold=0.

If you want pure self-oscillation experiments (no noise injection),
call `~ringGrid.(includeNoise: false)`. Combine with a high `fold`
baseline (e.g. `~setAllFilters.(\foldBaseline, 2)`) and/or a low `rq`
baseline (more resonance) to push loop gain above unity.

## Manual topology

If you want to hand-design a graph instead of generating one:

```supercollider
~makeGrid.(
    [ (id: \f1, type: \filter, freq: 110, rq: 0.03, slope: 2,
       freqLfoRate: 0.07, freqLfoDepth: 0.2),
      (id: \f2, type: \filter, freq: 165, rq: 0.05, slope: 1),
      (id: \m1, type: \mixer),
      (id: \x1, type: \mult) ],
    [ [\noise, \f1, 0.4],
      [\f1, \m1, 0.7], [\f2, \m1, 0.5],
      [\m1, \f2, 0.8],          // feedback into f2 via m1
      [\f1, \x1, 1], [\f2, \x1, 1],  // ring-mod f1 * f2
      [\x1, \outL, 0.4],
      [\m1, \outR, 0.4] ]);
```

The build will reject invalid arity (e.g. a `\filter` with two incoming edges)
before any synth starts.

## Output safety

Three nested ceilings protect speakers and ears:

1. `tanh()` inside every filter and multiplier — bounds the in-loop signal to
   `(-1, 1)`. Any edge-gain configuration is mathematically stable.
2. `LeakDC` after every saturator — feedback loops can pump DC, which would
   otherwise eat headroom and risk woofers.
3. Master chain: `LeakDC -> tanh(0.55x) -> Limiter(0.85, 10 ms) -> clip2(0.95)`.

If a graph still sounds wrong, `~panic.value` frees every synth and bus.

## Live editing

Each filter/mixer/mult synth is reachable via `~grid.nodes[\id].synth`:

```supercollider
~grid.nodes[\f1].synth.set(\freq, 200, \rq, 0.02);
~grid.nodes[\f3].synth.set(\freqLfoRate, 0.4, \freqLfoDepth, 0.6, \freqLfoShape, 2);

// Macros from the REPL (same calls the UI buttons make):

// "All-at-once" convenience helpers
~setSpread.(0);                       // collapse every per-param spread (filters + edges)
~setSpread.(2);                       // exaggerate every per-param spread
~setAllBaselinesIdentity.value;       // reset every baseline (filters + edges) to identity
~setFreqLevel.(0.5);                  // whole grid down an octave (= \freqBaseline=0.5)

// Per-parameter baseline (shifts the grid mean for that param)
~setAllFilters.(\freqBaseline, 0.5);     // freq baseline (multiplicative, default 1)
~setAllFilters.(\rqBaseline, 2);         // rq baseline (multiplicative, default 1)
~setAllFilters.(\slopeBaseline, 1);      // slope baseline (additive, default 0)
~setAllFilters.(\foldBaseline, 1.5);     // fold baseline (additive, default 0)
~setAllFilters.(\fmIndexBaseline, 200);  // fmIndex baseline (additive Hz, default 0)

// Per-parameter spread (scales each filter's deviation from the mean)
~setAllFilters.(\freqSpread,    0);   // collapse all freqs to (mean*baseline)
~setAllFilters.(\rqSpread,      0);
~setAllFilters.(\slopeSpread,   2);   // exaggerate slope variation
~setAllFilters.(\foldSpread,    0);
~setAllFilters.(\fmIndexSpread, 1);

// Edge gain baseline+spread (audio and FM are separate macros)
~setAllAudioEdges.(\gainBaseline, 0.3);  // boost every audio edge baseline
~setAllAudioEdges.(\gainSpread,   0);    // collapse audio edges to their port mean
~setAllFmEdges.(\gainBaseline,    -0.2);
~setAllFmEdges.(\gainSpread,      2);

// FM master switch (composes on top of the per-filter fmIndex baseline+spread)
~setAllFilters.(\fmIndexScale, 0);    // FM off (boot default)
~setAllFilters.(\fmIndexScale, 1);    // FM at per-filter levels
~setAllFilters.(\fmIndexScale, 4);    // FM crazy

~rerollFmIndex.(60, 400);             // randomize per-filter base fmIndex

// Generate a new topology in place:
~fbSpec = ~randomGrid.(seed: 99);
~makeGrid.(~fbSpec[\nodes], ~fbSpec[\edges]);

~panic.value;   // stop
```

Attach an IDE session to the running CLI server using the
`remoteFromIDE.scd` pattern from the `grain-looper` project (the OSC port is
logged when the CLI server boots).

## UI

A Qt window opens automatically a moment after the scene finishes loading.
It shows the topology as a layered graph (source on the left, filters,
mixers/multipliers, sinks on the right) and gives each filter a row of
`freq`, `rq`, `slope`, `fold`, and `fm idx (Hz)` sliders wired straight
to the running synth.

Both the topology panel and the macro panel are **scrollable** (fixed-
height viewport, taller inner canvas) and **hideable** (toggle button in
the header):

- **`hide topology` / `show topology`** — collapses the topology
  viewport. The macro panel and per-filter rows expand to fill the
  freed space.
- **`hide macros` / `show macros`** — collapses the macro viewport.
  Useful once you've dialled in a sound and just want a tall column of
  per-filter sliders.
- **`rebuild: random`** — tears down the current grid and builds a
  fresh random topology (same defaults as boot: 6 filters, 2 mixers,
  0 multipliers, new seed). The window refreshes automatically so the
  topology view and per-filter sliders bind to the new synths.
- **`rebuild: ring`** — tears down the current grid and builds a
  cyclic ring (6 filters by default, noise excitation on, FM topology
  off). Same auto-refresh. For a ring with FM topology, more filters,
  or no noise excitation, call `~ringGrid.(...)` from the REPL and
  follow with `~refreshUI.value` (see the **Ring topology generator**
  section below).
- **`reset macros`** — one-click "back to defaults". Snaps every macro
  slider in the panel to its identity value AND broadcasts the change
  to the running synths. Per-filter sliders in the bottom panel and
  per-edge `gain` values are **not** touched; only the global macros are
  reset. Identity values:
  - LFO scales: `rate=1`, `depth=1` (so the per-LFO settings come back
    fully alive at as-generated speed/depth).
  - Filter baselines: `freq=1`, `rq=1` (log identity), `slope=0`,
    `fold=0`, `fm idx=0` (linear identity).
  - All filter spreads: `1` (no-op, every filter at its per-filter
    value).
  - Edge gain baselines: `audio=0`, `fm=0`; both spreads: `1`.
  - FM master amount: `0` (FM off, matching the boot default).
- The topology canvas grows with the number of filters so big grids
  don't get cramped; the macro canvas is sized to fit all the
  per-parameter baseline+spread rows. Drag the side scrollbar to see
  whichever rows are off-screen.

Edges are color-coded:

- gray straight line — forward audio edge (signal flow left → right)
- red curved arc — backward / feedback audio edge
- amber curved arc with a diamond arrowhead — audio-rate linear FM edge

- The window header has a **panic** button (same as `~panic.value`).
- Closing the window leaves the audio running; reopen with `~showUI.value`.
- After `~makeGrid` rebuilds the topology, call `~refreshUI.value` so the
  controls bind to the new synths and the topology view repaints.
- `~hideUI.value` closes the window without freeing audio.

### Macro panel

Between the topology view and the per-filter sliders there's a global
macro panel with four groups (each inside a scrollable canvas, so the
whole panel collapses with the `hide macros` button in the header):

#### LFO macros

Drives every LFO in the grid at once — covers all five filter LFOs
(`freq`, `rq`, `slope`, `fold`, `fmIndex`) *and* the gain LFO on every
`\fbEdge` synth:

- **LFO rate ×** — multiplies every LFO's rate (0.05 – 20×, log).
  Pull it down for slow drifts, push it up for vibrato / FM territory.
- **LFO depth ×** — multiplies every LFO's depth (0 – 2×, linear).
  At 0 the modulation is silenced without losing the per-LFO settings.
- **character:** re-rolls all LFO *shapes* on every filter from a
  preset pool:
  - `smooth` → sin / tri / smooth-noise
  - `periodic` → sin / tri / saw
  - `pulses` → mostly LFPulse with some saw bite
  - `glitch` → pulses + sample-and-hold noise
  - `random` → mostly noise sources (smooth + S&H + pulse)
  - `mixed` → uniform draw from the full 0..5 shape pool
- **speed:** re-rolls every LFO rate (`slow` = 0.01..0.2 Hz drifts,
  `medium` = 0.1..1 Hz wobble, `fast` = 0.5..5 Hz vibrato, `mixed` =
  spans the whole range).
- **depths:** `re-roll` randomizes per-LFO depths within musical ranges;
  `zero` silences modulation without resetting rates/shapes.

The shape pool is six LFOs in this order:
`0 = SinOsc`, `1 = LFTri`, `2 = LFSaw`, `3 = LFPulse`,
`4 = LFNoise1` (smooth random ramps), `5 = LFNoise0` (sample-and-hold steps).
Shapes 4/5 are the "random" and "glitch" flavours.

#### Filter / waveshaper baseline + spread

One compact row per parameter (`freq`, `rq`, `slope`, `fold`, `fm idx`).
Each row exposes **two** sliders that shape the whole grid at once:

- **baseline** — *shifts the grid mean for this parameter.* Identity
  values are slider-marked and centred:
  - `freq`, `rq` (log-distributed): **multiplicative**, default **1**.
    `0.5` halves the mean (down 1 oct for `freq`), `2` doubles it.
  - `slope`, `fold`, `fm idx` (linear): **additive**, default **0**.
    `+1` shifts the mean up by 1 unit, `-1` shifts it down.
- **spread** — *scales each filter's deviation from the (post-baseline)
  mean.* Identity is **1**. Compose with the baseline:
  - **spread = 0** → every filter collapses to `(mean + baseline)`. The
    whole grid becomes a single voice repeated N times for that
    parameter; combine across all rows to fully homogenise the grid.
  - **spread = 1** (default) → original per-filter values (no-op).
  - **spread > 1** → filters are pushed *further* from the mean,
    exaggerating the timbral spread; up to spread = 3 in the slider,
    capped to safe parameter ranges inside the SynthDef.

Interpolation is **log-space** for `freq`/`rq` (musically uniform) and
**linear** for `slope`/`fold`/`fm idx`. The grid means are snapshot once
at `~makeGrid` time, printed in the boot log, and stored in
`~grid[\spreadMeans]`.

Math inside `\fbBandpass`, before the LFO term, FM term and the audio-
chain clamps:

```
freqEff    = freqMean * freqBaseline * (freq / freqMean) ^ freqSpread
rqEff      = rqMean   * rqBaseline   * (rq   / rqMean)   ^ rqSpread
slopeEff   = (slopeMean   + slopeBaseline)   + (slope   - slopeMean)   * slopeSpread
foldEff    = (foldMean    + foldBaseline)    + (fold    - foldMean)    * foldSpread
fmIndexEff = (fmIndexMean + fmIndexBaseline) + (fmIndex - fmIndexMean) * fmIndexSpread
fmHz       = fmInput * fmIndexEff * fmIndexScale    // master FM switch below
```

#### Edge-gain baseline + spread

Same compact row format, one per port:

- **audio** — baseline+spread on every audio-port edge's gain.
- **fm**    — baseline+spread on every FM-port edge's gain.

Both are linear (edge gains are signed `[-3, 3]`):

```
gainEff = (gainMean + gainBaseline) + (gain - gainMean) * gainSpread
```

`gainMean` is per-port (audio mean vs FM mean), snapshot at `~makeGrid`
time and baked into each `\fbEdge` synth. Useful settings:

- `spread = 0` → every edge in that port collapses to its port mean +
  baseline. The connections all hit at the same nominal level — great
  for steering an unruly grid into something more focused.
- `baseline = +1` (audio) → uniformly boost every audio edge by `+1` on
  top of its per-edge value, then re-apply spread around the boosted
  mean. Push grids into self-oscillation.
- `baseline = -mean` + `spread = 0` → mute every edge in that port.

Per-edge LFOs continue to modulate on top of the baseline+spread result,
clipped to `[-3, 3]` before going into the bus.

#### FM master

A simpler, single-knob "FM on/off + amount" macro that **composes on
top** of the per-filter `fmIndex` baseline+spread above:

- **FM amount ×** — multiplies every filter's effective `fmIndex` after
  baseline+spread (0 – 5×, linear). **Defaults to 0** so FM is muted at
  boot regardless of any FM edges in the topology; click `musical` (×1)
  or `wild`/`crazy` (×2.5/×4) to opt in, or slide it up by hand. At 1×
  you hear the baseline+spread-effective `fmIndex` exactly as set; at
  4–5× the carrier swings wildly into clangourous sideband territory.
  Drives the `\fmIndexScale` control on every filter synth via
  `~setAllFilters`.
- **FM presets:** snap the *FM amount* slider to canonical positions.
  - `off` → 0 (FM muted)
  - `subtle` → 0.3
  - `musical` → 1
  - `wild` → 2.5
  - `crazy` → 4
  - `re-roll` → randomizes per-filter `fmIndex` in 60..400 Hz (does
    **not** move the amount slider; raise it above 0 to hear the result)

If you also want to fade FM in/out *per filter* (e.g. detune the
modulation amount around a non-zero mean), use the per-filter `fm idx`
row in the **Filter / waveshaper baseline + spread** section above —
the master slider scales the result uniformly.

### Live edge control

Every edge in the running grid is reachable via `~grid.edgeRecords[i]`:

```supercollider
~grid.edgeRecords.size;                              // how many edges
~grid.edgeRecords[3];                                // (src:, dst:, synth:, ...)
~grid.edgeRecords[3].synth.set(\gain, 0.8);
~grid.edgeRecords[3].synth.set(
    \gainLfoRate, 0.4, \gainLfoDepth, 0.25, \gainLfoShape, 5
);
```

`~edgeSynths.value` returns just the synth references, in declaration
order, if you want to bulk-`.set` them yourself. Two port-filtered
helpers exist for the macro panel:

- `~audioEdgeSynths.value` — only audio-port edges.
- `~fmEdgeSynths.value` — only FM-port edges.

And the per-port broadcast wrappers (used by the edge-gain rows in the
macro panel): `~setAllAudioEdges.(\key, val)`, `~setAllFmEdges.(\key, val)`.
`~setAllLfo.(\key, val)` is shorter when you specifically want to hit
every LFO-bearing synth (filters *and* both edge ports at once).

If you don't see a window, the most likely cause is that `sclang` was
invoked without Qt support; the bundled `/Applications/SuperCollider.app`
`sclang` (which `run.sh` uses by default) does include Qt.

## Layout

- `main.scd` — boot server, beep, load `lib/*.scd` in lexical order.
- `lib/00-defs.scd` — SynthDefs: `\fbNoise`, `\fbEdge`, `\fbBandpass`
  (with audio + FM inputs), `\fbMixer`, `\fbMult_2..8`, `\fbMasterOut`.
- `lib/10-engine.scd` — `~makeGrid`, `~randomGrid`, `~printGrid`, `~panic`.
- `lib/20-scene.scd` — generates and runs a topology at startup.
  Set `~fbTopology = \ring` (or `\random`, the default) and optionally
  `~fbSeed` before this file loads to pick the boot topology.
- `lib/30-ui.scd` — Qt window: topology view + per-filter sliders
  (`~showUI`, `~refreshUI`, `~hideUI`).
