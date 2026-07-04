# matrix

A connection-matrix resonator bank. A fixed set of **modal** resonator
**nodes** (a `DynKlank` partial bank + wavefolder — the "filter +
waveshaper" unit) is always running. A toggle **matrix** decides who feeds
whom. The matrix starts empty (silent); you patch connections, strike or
excite nodes, then sweep the global resonator macros.

Each node is a small bank of tuned partials, so struck with a click it
rings like a bell/bar and fed noise it shimmers — glassy, metallic, and
resonant out of the box, with an explicit **ring time** (crisp ↔ lush) and
a **harmonic ↔ metallic** morph.

```bash
./run.sh matrix
```

A 440 Hz beep confirms the output device, then the matrix window opens.

## Concept

Unlike `feedback` (which regenerates the whole graph for every topology
change), `matrix` pre-allocates **every node and every possible edge** as
a persistent synth. An edge that's "off" simply has gain 0. Toggling a
matrix cell ramps that edge's gain up or down (~80 ms), so connecting and
disconnecting is **glitch-free** — no synth is ever freed or rebuilt
while you patch.

### The resonator (node)

Each node is **modal synthesis** (`DynKlank`): a bank of 5 tuned partials
excited by the node's input. Why modal instead of a bandpass filter? A
single bandpass gives one partial and couples its ring length to pitch;
modal resonators give a full **inharmonic** spectrum (the essence of
glassy/metallic/bell timbres) plus an explicit **decay time** decoupled
from pitch — exactly the two axes these sounds live on. The `sin`
wavefolder after the bank adds grit/metallic edge. Partial ratios morph
from harmonic (`1,2,3,4,5` → woody/mallet) to free-bar (`1, 2.76, 5.40,
8.93, 13.34` → bell/metal) via the **inharmonicity** macro.

### The matrix

```
            dst:  n1   n2   n3   ...  nN    L    R
   src
   noise          ·    ·    ·    ·    ·     ·    ·
   n1             —    ·    ·    ·    ·     ·    ·
   n2             ·    —    ·    ·    ·     ·    ·
   ...
   nN             ·    ·    ·    —          ·    ·
```

- **Rows = sources**: `noise` (pink-noise excitation) + every node.
- **Columns = destinations**: every node + `L` / `R` (stereo master taps).
- The interior N×N block is the **directed node graph** (`ni → nj` means
  node *i*'s output is summed into node *j*'s input).
- The `noise` row is **excitation routing** — a node makes no sound until
  something feeds it (noise, or another already-excited node).
- The `L` / `R` columns are **output taps**.
- Node self-cells (`ni → ni`) are blanked: no direct self-loops. Route a
  node through another node if you want a feedback loop.

Cycles are legal (every edge reads via `InFeedback`, 1-block ≈ 1.3 ms
delay), so `n1 → n2 → n1` is a resonant feedback loop.

### Out of the box

The bank has **6 nodes** tuned geometrically across 3 octaves from ~65 Hz
(C2): `65, 98.5, 149, 226, 343, 520 Hz`. Lower nodes ring longer and more
woody; upper nodes are shorter, brighter, and more metallic (so the
defaults already span your sound targets). The wavefolder starts off.
Change the size / tuning by setting `~mxNumNodes`, `~mxBaseFreq`,
`~mxSpreadOct` before the scene loads (or edit `lib/20-scene.scd`).

## UI

Three panels:

### 1. Connection matrix

A grid of toggle cells. Click a cell to connect `src → dst`; click again
to disconnect. Cells are tinted by destination type (blue = into a node,
green = to an output tap). Header buttons:

- **clear matrix** — turn every edge off (back to empty).
- **reset macros** — snap every macro slider back to its default
  (connections are left untouched).
- **panic** — free everything and close the window.

### 2. Strike panel

One **strike** button per node (`n1 … nN`) plus an **all** button. Clicking
fires a one-shot percussive excitation into that node's input, so its
modal resonators ring at their pitches — a struck bell/bar. The node only
sounds if it's routed somewhere (e.g. `n3 → L/R`), so strikes work even
with the `noise` row off — that's how you play the bank as a percussion
instrument instead of a drone.

The strike envelope/exciter is shared by all buttons and tunable live:

| control | what it does | default |
|---------|--------------|---------|
| **attack (s)** | rise time of the burst | 0.003 |
| **decay (s)** | fall time (how long the resonators are fed) | 0.25 |
| **strike level** | burst amplitude | 0.6 |
| **shape** | envelope curvature: `lin` (linear), `exp` (fast/natural settle), `log` (slow settle) | exp |
| **exciter** | `noise` (full mallet), `click` (single impulse — purest, glassiest ring), `dust` (sprinkle of grains — bubbly) | noise |

Defaults give a snappy "regular pulse". For **crisp creatures**: `click`
exciter + short **decay / ring time** + low fold. For **bubbly**: `dust`
exciter. Long ring time + high inharmonicity = long glassy/metallic tones.

### 3. Macro panel

Global controls that sweep **every** node / edge at once. Per-node base
values stay intact; the macros shift or scale them around the bank mean
(snapshot at build time, printed in the boot log and in `~mx[\means]`).

**Modal resonator macros:**

| slider | what it does | default |
|--------|--------------|---------|
| **freq level (×)** | multiply every node's fundamental (transpose the bank) | 1 |
| **decay / ring time (×)** | scale every node's ring time — **the crisp ↔ lush axis**, decoupled from pitch | 1 |
| **inharmonicity** | morph partials harmonic → metallic: **−1 = woody/mallet, 0 = as-is, +1 = bell/glassy/metal** | 0 |
| **brightness** | partial amplitude tilt: −1 = dark (few high partials) → +1 = bright | 0 |
| **fold / waveshaper (+)** | raise the wavefolder index on every node (0 = clean → 5 = dense folds / grit) | 0 |
| **spread** | interpolate each node's params around the bank mean: **0 = unison** (all nodes collapse to one timbre), 1 = as-is, >1 = diverge | 1 |
| **motion** | one knob (0–1) that raises gentle freq-vibrato + inharm-shimmer + fold-drift LFOs so the static bank breathes | 0 |

`freq`/`decay` interpolate in log space (musically uniform);
`inharmonicity`/`brightness`/`fold` linearly. All are clipped to safe
ranges inside the SynthDef.

**Routing macros:**

| slider | what it does | default |
|--------|--------------|---------|
| **edge gain (×)** | scale the gain of every *on* edge together (off edges stay silent) | 1 |
| **LFO rate (×)** | scale every LFO rate (node motion + edge gain LFOs) | 1 |

## Live control from the REPL

The bank lives in the `~mx` Event. Everything the UI does is also a
function call:

```supercollider
// Patch connections
~setEdge.(\noise, \n1, true);      // excite node 1
~setEdge.(\n1, \n2, true);         // n1 -> n2
~setEdge.(\n2, \n1, true);         // n2 -> n1  (feedback loop)
~setEdge.(\n1, \outL, true);       // n1 -> left
~setEdge.(\n2, \outR, true);       // n2 -> right
~toggleEdge.(\n1, \n2);            // flip one cell
~isEdgeOn.(\n1, \n2);              // query
~clearMatrix.value;                // all off

// Strikes (percussive excitation -> a node's input)
~strike.(\n3);                     // ping node 3 (route n3 -> L/R to hear it)
~strikeAll.value;                  // ping every node
~mxStrikeType = 1;                 // 0 = noise, 1 = click (glassy), 2 = dust
~mxStrikeAtk = 0.001;              // tune the shared strike envelope...
~mxStrikeDcy = 0.8;                // ...longer decay = longer ring feed
~mxStrikeCurve = 0;                // 0 = linear, -4 = exp, +4 = log
~mxStrikeAmp = 0.8;

// Sweep macros (same as the sliders)
~setAllNodes.(\freqBaseline, 0.5);  // whole bank down an octave
~setAllNodes.(\decayBaseline, 3);   // long, lush ring
~setAllNodes.(\inharmBaseline, 1);  // push every node toward metallic
~setAllNodes.(\brightBaseline, 0.6);// open up the high partials
~setAllNodes.(\foldBaseline, 3);    // crank the wavefolder
~setSpread.(0);                     // collapse to unison
~setSpread.(2.5);                   // exaggerate the spread
~setMotion.(0.6);                   // bring it alive
~setAllEdges.(\gainSpread, 1.8);    // hotter feedback (careful!)
~resetMacros.value;                 // macros back to identity

// Rebuild a different-sized bank
~buildMatrix.(8, 55, 4);           // 8 nodes, base ~A1, 4 octaves
~refreshUI.value;                  // rebind the window

~mxPanic.value;                    // stop everything
```

Individual node / edge synths are reachable too:

```supercollider
~mx.nodes[\n1].synth.set(\freq, 110, \decay, 4, \inharm, 0.8);
~mx.edges[\n1][\n2].synth.set(\gain, 0.9);
~mxNodeSynths.value;   // all node synths
~mxEdgeSynths.value;   // all edge synths
```

## Suggested patches

**Lush / textural drone (glassy, metallic):**

1. Toggle `noise → n1` (node 1 starts shimmering).
2. Toggle `n1 → L` and `n1 → R` (you hear it).
3. Toggle `n1 → n2` and `n2 → n1` — a feedback loop; nudge **edge gain**
   up to make it sing.
4. Raise **decay / ring time** and **inharmonicity** for long
   glassy/metallic tones, **fold** for grit, **motion** for movement, and
   try **spread = 0** to collapse the bank onto one pitch.

**Crisp short "creatures" (bubbly, crystal, funky):**

1. Leave the `noise` row off; route a few nodes to `L`/`R`.
2. Set the exciter to **click** (or **dust** for bubbly), shorten
   **decay / ring time**, and hit the per-node **strike** buttons.
3. Push **inharmonicity** up for metallic pings; vary the strike
   **decay**/**shape** for funkier envelopes.

## Output safety

Same defense-in-depth as `feedback`:

1. A decay-based make-up compensation keeps long-ringing banks from
   piling up energy and slamming the limiter.
2. `tanh()` inside every node bounds the in-loop signal to (−1, 1).
3. `LeakDC` after the folder stops DC drift from feedback loops.
4. `\mxEdge` clips gain to [−3, 3].
5. Master chain: `LeakDC → tanh → Limiter(0.85) → clip2(0.95)`.

`~mxPanic.value` frees every synth and bus if anything misbehaves.

## Audio device

Auto-detects `UltraLite-mk5` if present, else the macOS default. Override
with `MX_OUT_DEVICE="MacBook Air Speakers" ./run.sh matrix`.

## Layout

- `main.scd` — boot server, beep, load `lib/*.scd` in lexical order.
- `lib/00-defs.scd` — SynthDefs: `\mxNoise`, `\mxStrike` (percussive
  exciter: noise/click/dust), `\mxEdge`, `\mxNode` (modal `DynKlank`
  resonator + waveshaper), `\mxMasterOut`.
- `lib/10-engine.scd` — `~buildMatrix`, `~setEdge` / `~toggleEdge` /
  `~clearMatrix`, `~strike` / `~strikeAll`, macro broadcasters, `~mxPanic`.
- `lib/20-scene.scd` — builds the bank with an empty matrix at boot.
- `lib/30-ui.scd` — the matrix toggle grid + strike panel + macro panel
  (`~showUI`, `~refreshUI`, `~hideUI`).
- `scripts/syntax-check.scd` — parse every lib file without running it.
- `scripts/diag-matrix.scd` — headless audio smoke test (empty → patched
  → feedback → strike).
```
/Applications/SuperCollider.app/Contents/MacOS/sclang projects/matrix/scripts/diag-matrix.scd
```
