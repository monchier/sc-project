// Default scene: generate a topology and run it.
//
// Each run of the project produces a different graph unless ~fbSeed is set
// to a non-nil value. Set ~fbSeed before this file loads (or just edit the
// number here) to make a particular topology reproducible.
//
// ~fbTopology picks between:
//   \random  - the default randomly wired grid (filters + mixers + sinks)
//   \ring    - a cyclic ring f1 -> f2 -> ... -> fN -> f1, with noise
//              excitation feeding f1 and stereo taps at f1 / f[N/2].
// Set ~fbTopology before this file loads to pick at boot, or use the
// "rebuild: random / ring" buttons in the UI header to swap live.

(
~fbSeed     = ~fbSeed     ? Date.getDate.rawSeconds.asInteger;
~fbTopology = ~fbTopology ? \random;

~fbSpec = switch (~fbTopology,
	\ring, {
		~ringGrid.(
			numFilters:   6,
			includeNoise: true,
			includeFm:    false,
			seed:         ~fbSeed
		)
	},
	{
		// Default: random grid (covers \random and any unknown value).
		~randomGrid.(
			numFilters: 6,
			numMixers:  2,
			numMults:   0,
			seed:       ~fbSeed
		)
	}
);
~fbLastTopology = ~fbTopology;

"".postln;
"--- 20-scene.scd: topology = % seed = % ---".format(~fbTopology, ~fbSeed).postln;
~printGrid.(~fbSpec);

~makeGrid.(~fbSpec[\nodes], ~fbSpec[\edges]);

"".postln;
"  Pick a topology at boot:".postln;
"    ~fbTopology = \\ring;   ~fbSeed = 42;   thisProcess.recompile;".postln;
"  Reseed and rebuild (random):".postln;
"    ~fbSpec = ~randomGrid.(seed: 12345); ~makeGrid.(~fbSpec[\\nodes], ~fbSpec[\\edges])".postln;
"  Rebuild as ring with FM topology too:".postln;
"    ~fbSpec = ~ringGrid.(numFilters: 8, includeFm: true, seed: 7)".postln;
"    ~makeGrid.(~fbSpec[\\nodes], ~fbSpec[\\edges])".postln;
"  Manual topology:".postln;
"    ~makeGrid.(".postln;
"      [ (id: \\f1, type: \\filter, freq: 220, rq: 0.04, slope: 2),".postln;
"        (id: \\f2, type: \\filter, freq: 330, rq: 0.05, slope: 1),".postln;
"        (id: \\m1, type: \\mixer) ],".postln;
"      [ [\\noise, \\f1, 0.3], [\\noise, \\f2, 0.3],".postln;
"        [\\f1, \\m1, 0.7], [\\f2, \\m1, 0.7],".postln;
"        [\\m1, \\outL, 0.5], [\\m1, \\outR, 0.5] ])".postln;
"  Tweak live:".postln;
"    ~grid.nodes[\\f1].synth.set(\\freq, 200, \\rq, 0.02)".postln;
"  Stop everything:".postln;
"    ~panic.value".postln;
)
