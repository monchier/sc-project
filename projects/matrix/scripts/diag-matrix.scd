// Diagnostic: build the bank, verify it's silent with an empty matrix,
// then patch a small chain (noise -> n1 -> n2 -> outL/outR) and confirm
// audio flows. Also strikes a node (noise + click exciters) to confirm
// the modal resonators ring. Measures master-bus peak / rms per phase.
//
// Run with the bundled SC:
//   /Applications/SuperCollider.app/Contents/MacOS/sclang scripts/diag-matrix.scd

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

	// Load defs + engine only (skip scene + UI: we build manually and Qt
	// isn't needed for an audio-only check).
	libFiles.do({ |f|
		if ((f.fileName != "30-ui.scd") and: { f.fileName != "20-scene.scd" }) {
			("loading: " ++ f.fileName).postln;
			f.fullPath.load;
		};
	});
	s.sync;
	"--- diag-matrix: defs + engine loaded ---".postln;

	measure = { |label|
		var peakL = 0, peakR = 0, sumSqL = 0, sumSqR = 0, samples = 0;
		var listener, ready = Condition.new;
		SynthDef(\diagMxMeter, { |inBusL, inBusR|
			var l = In.ar(inBusL, 1), r = In.ar(inBusR, 1);
			var pL = Peak.ar(l, Impulse.kr(10)).lag(0.05);
			var pR = Peak.ar(r, Impulse.kr(10)).lag(0.05);
			SendReply.kr(Impulse.kr(10), '/diagMxMeter',
				[pL, pR, RunningSum.rms(l, 2048), RunningSum.rms(r, 2048)]);
		}).add;
		s.sync;
		Synth(\diagMxMeter,
			[\inBusL, ~mx[\masterL], \inBusR, ~mx[\masterR]],
			target: ~mx[\groups].last, addAction: \addToTail);
		listener = OSCFunc({ |msg|
			if (msg[3] > peakL) { peakL = msg[3] };
			if (msg[4] > peakR) { peakR = msg[4] };
			sumSqL = sumSqL + (msg[5] * msg[5]);
			sumSqR = sumSqR + (msg[6] * msg[6]);
			samples = samples + 1;
		}, '/diagMxMeter');
		SystemClock.sched(2.0, {
			"--- % ---".format(label).postln;
			"  peak L=% R=%   rms L=% R=%".format(
				peakL.round(0.0001), peakR.round(0.0001),
				(sumSqL / samples.max(1)).sqrt.round(0.0001),
				(sumSqR / samples.max(1)).sqrt.round(0.0001)).postln;
			listener.free; ready.unhang; nil;
		});
		ready.hang;
		[peakL, peakR]
	};

	~buildMatrix.(6, 65, 3);
	s.sync;

	// Phase 1: empty matrix -- expect silence.
	block({
		var p = measure.("empty matrix (expect silent)");
		if ((p[0] < 0.0005) and: { p[1] < 0.0005 }) {
			"  >>> OK: empty matrix is silent.".postln;
		} {
			"  >>> WARN: empty matrix is NOT silent!".postln;
		};
	});

	// Phase 2: patch noise -> n1 -> n2 -> out (stereo).
	~setEdge.(\noise, \n1, true);
	~setEdge.(\n1, \n2, true);
	~setEdge.(\n2, \outL, true);
	~setEdge.(\n1, \outR, true);
	0.3.wait;
	block({
		var p = measure.("patched noise->n1->n2->out");
		if ((p[0] > 0.0005) or: { p[1] > 0.0005 }) {
			"  >>> OK: audio is flowing through the patched chain.".postln;
		} {
			"  >>> WARN: patched chain is silent!".postln;
		};
	});

	// Phase 3: crank the wavefolder + add a feedback edge n2 -> n1.
	~setEdge.(\n2, \n1, true);
	~setAllNodes.(\foldBaseline, 2.5);
	~setMotion.(0.5);
	0.3.wait;
	measure.("+ feedback n2->n1, fold=2.5, motion=0.5");

	// Phase 4: strikes. Clear everything, route ONLY n3 -> out (no noise),
	// confirm silence, then strike n3 and confirm it rings.
	~clearMatrix.value;
	~resetMacros.value;
	~setEdge.(\n3, \outL, true);
	~setEdge.(\n3, \outR, true);
	0.3.wait;
	block({
		var p = measure.("n3->out, no excitation (expect silent)");
		if ((p[0] < 0.0005) and: { p[1] < 0.0005 }) {
			"  >>> OK: idle (no strike) is silent.".postln;
		} {
			"  >>> WARN: idle is NOT silent!".postln;
		};
	});

	~mxStrikeDcy = 1.5;            // longer decay so the ring is easy to catch
	~strike.(\n3);
	0.05.wait;
	block({
		var p = measure.("after ~strike.(n3), noise exciter");
		if ((p[0] > 0.0005) or: { p[1] > 0.0005 }) {
			"  >>> OK: strike excited the node (it's ringing).".postln;
		} {
			"  >>> WARN: strike produced no audio!".postln;
		};
	});

	// Phase 5: click exciter (purest modal ring).
	~mxStrikeType = 1;
	~strike.(\n3);
	0.05.wait;
	block({
		var p = measure.("after ~strike.(n3), CLICK exciter");
		if ((p[0] > 0.0005) or: { p[1] > 0.0005 }) {
			"  >>> OK: click exciter rings the resonator.".postln;
		} {
			"  >>> WARN: click exciter produced no audio!".postln;
		};
	});

	"--- diag-matrix: done ---".postln;
	s.quit; 0.exit; nil;
});
)
