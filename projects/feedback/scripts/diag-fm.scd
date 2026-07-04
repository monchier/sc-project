// Diagnostic: build a small random feedback grid (4 filters, 1 mixer, no
// mults) WITH the new linear-FM topology, measure 2.5 s of audio on the
// master bus, and report peak / RMS so we can verify the FM code paths
// don't break audio flow.
//
// Run with the bundled SC:
//   /Applications/SuperCollider.app/Contents/MacOS/sclang scripts/diag-fm.scd
//
// Exit code 0 always; verdict is printed.

(
var scriptDir = PathName(thisProcess.nowExecutingPath).parentPath;
var root      = PathName(scriptDir).parentPath;
var libDir    = root +/+ "lib";
var libFiles  = PathName(libDir).files
	.select({ |f| f.extension == "scd" })
	.sort({ |a, b| a.fileName < b.fileName });

s.options.numInputBusChannels  = 0;
s.options.numOutputBusChannels = 2;

s.waitForBoot({
	var spec, peakL = 0, peakR = 0, sumSqL = 0, sumSqR = 0, samples = 0;
	var listener;

	// Load every lib file in order so SynthDefs + engine + scene helpers
	// are all available. We skip 30-ui.scd because Qt is not always usable
	// in headless contexts; loading it here is harmless on macOS but
	// unnecessary for this audio-only check.
	libFiles.do({ |f|
		if (f.fileName != "30-ui.scd") {
			("loading: " ++ f.fileName).postln;
			f.fullPath.load;
		};
	});
	s.sync;

	"--- diag-fm: defs + engine loaded ---".postln;

	// Build a small but representative random grid that exercises FM edges.
	thisThread.randSeed = 42;
	spec = ~randomGrid.(numFilters: 4, numMixers: 1, numMults: 0, seed: 42);
	~printGrid.(spec);

	~grid = ~makeGrid.(spec.nodes, spec.edges);

	// Sanity: count FM vs audio edges.
	block({
		var fmCount = ~grid.edgeRecords.select({ |er| er[\port] == \fm }).size;
		var audioCount = ~grid.edgeRecords.select({ |er| er[\port] == \audio }).size;
		"--- diag-fm: edges = % audio + % FM = % total ---".format(
			audioCount, fmCount, ~grid.edgeRecords.size).postln;
		if (fmCount < 1) {
			"  WARN: no FM edges in grid -- random seed may need adjusting".postln;
		};
	});

	SynthDef(\diagFmMeter, { |inBusL, inBusR|
		var l = In.ar(inBusL, 1);
		var r = In.ar(inBusR, 1);
		var pL = Peak.ar(l, Impulse.kr(10)).lag(0.05);
		var pR = Peak.ar(r, Impulse.kr(10)).lag(0.05);
		var rmsL = RunningSum.rms(l, 2048);
		var rmsR = RunningSum.rms(r, 2048);
		SendReply.kr(Impulse.kr(10), '/diagFmMeter', [pL, pR, rmsL, rmsR]);
	}).add;
	s.sync;

	// Tap the master sink buses. ~grid.nodes[\outL].sinkBus is masterL.
	block({
		var ml = ~grid[\nodes][\outL][\sinkBus];
		var mr = ~grid[\nodes][\outR][\sinkBus];
		Synth(\diagFmMeter,
			[\inBusL, ml, \inBusR, mr],
			target: ~grid[\groups].last,
			addAction: \addToTail);
	});

	listener = OSCFunc({ |msg|
		var pL = msg[3], pR = msg[4], rL = msg[5], rR = msg[6];
		if (pL > peakL) { peakL = pL };
		if (pR > peakR) { peakR = pR };
		sumSqL = sumSqL + (rL * rL);
		sumSqR = sumSqR + (rR * rR);
		samples = samples + 1;
	}, '/diagFmMeter');

	"--- diag-fm: measuring for 2.5 s... ---".postln;

	SystemClock.sched(2.5, {
		var avgRmsL = (sumSqL / samples.max(1)).sqrt;
		var avgRmsR = (sumSqR / samples.max(1)).sqrt;
		"".postln;
		"--- diag-fm: results ---".postln;
		"  peak  L = %  R = %".format(peakL.round(0.0001), peakR.round(0.0001)).postln;
		"  rms   L = %  R = %".format(avgRmsL.round(0.0001), avgRmsR.round(0.0001)).postln;
		"  samples = %".format(samples).postln;
		if (peakL < 0.0005 and: { peakR < 0.0005 }) {
			"  >>> VERDICT: silent.  FM path may have broken signal flow.".postln;
		} {
			"  >>> VERDICT: audio is flowing through a grid with FM edges.".postln;
		};
		listener.free;
		s.quit;
		0.exit;
		nil;
	});

	nil;
});
)
