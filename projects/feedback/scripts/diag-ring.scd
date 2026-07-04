// Diagnostic: build the cyclic ring topology two ways (with noise
// excitation and without) and measure 2.5 s of master-bus audio for
// each. The "with noise" case should produce healthy audio; the
// "without noise" case is expected to be silent (linear ring of BPFs
// with loop gain < 1 has no excitation source) unless the wavefolder
// pushes loop gain above unity from numerical noise.
//
// Run with the bundled SC:
//   /Applications/SuperCollider.app/Contents/MacOS/sclang scripts/diag-ring.scd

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
	var measure;

	libFiles.do({ |f|
		if (f.fileName != "30-ui.scd" and: { f.fileName != "20-scene.scd" }) {
			("loading: " ++ f.fileName).postln;
			f.fullPath.load;
		};
	});
	s.sync;
	"--- diag-ring: defs + engine loaded ---".postln;

	// Reusable measurement: build the spec, ~makeGrid, measure 2.5 s,
	// report peak / rms.
	measure = { |label, spec|
		var peakL = 0, peakR = 0, sumSqL = 0, sumSqR = 0, samples = 0;
		var listener, ready = Condition.new;
		var meterDef;

		"--- diag-ring: % ---".format(label).postln;
		~printGrid.(spec);
		~grid = ~makeGrid.(spec[\nodes], spec[\edges]);

		meterDef = SynthDef(\diagRingMeter, { |inBusL, inBusR|
			var l = In.ar(inBusL, 1);
			var r = In.ar(inBusR, 1);
			var pL = Peak.ar(l, Impulse.kr(10)).lag(0.05);
			var pR = Peak.ar(r, Impulse.kr(10)).lag(0.05);
			var rmsL = RunningSum.rms(l, 2048);
			var rmsR = RunningSum.rms(r, 2048);
			SendReply.kr(Impulse.kr(10), '/diagRingMeter', [pL, pR, rmsL, rmsR]);
		}).add;
		s.sync;

		block({
			var ml = ~grid[\nodes][\outL][\sinkBus];
			var mr = ~grid[\nodes][\outR][\sinkBus];
			Synth(\diagRingMeter,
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
		}, '/diagRingMeter');

		SystemClock.sched(2.5, {
			var avgRmsL = (sumSqL / samples.max(1)).sqrt;
			var avgRmsR = (sumSqR / samples.max(1)).sqrt;
			"  peak  L = %  R = %".format(peakL.round(0.0001), peakR.round(0.0001)).postln;
			"  rms   L = %  R = %".format(avgRmsL.round(0.0001), avgRmsR.round(0.0001)).postln;
			"  samples = %".format(samples).postln;
			if (peakL < 0.0005 and: { peakR < 0.0005 }) {
				"  >>> VERDICT: silent.".postln;
			} {
				"  >>> VERDICT: audio is flowing.".postln;
			};
			listener.free;
			~panic.value;
			ready.unhang;
			nil;
		});
		ready.hang;
	};

	// Case 1: ring with noise excitation (expected: audible).
	thisThread.randSeed = 42;
	measure.("ring (noise on, FM off, 6 filters)",
		~ringGrid.(numFilters: 6, includeNoise: true, includeFm: false, seed: 42));

	0.5.wait;

	// Case 2: ring without noise excitation (expected: silent or near-silent
	// for a pure linear ring -- this validates the warning in the README).
	thisThread.randSeed = 7;
	measure.("ring (noise OFF, FM off, 6 filters) -- expect ~silent",
		~ringGrid.(numFilters: 6, includeNoise: false, includeFm: false, seed: 7));

	0.5.wait;

	// Case 3: ring with noise + FM (expected: audible, more clangourous).
	thisThread.randSeed = 99;
	measure.("ring (noise on, FM on, 6 filters)",
		~ringGrid.(numFilters: 6, includeNoise: true, includeFm: true, seed: 99));

	"--- diag-ring: done ---".postln;
	s.quit;
	0.exit;
	nil;
});
)
