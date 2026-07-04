// Diagnostic: build a minimal feedback graph (noise -> f1 -> outL/R) using the
// exact \fbBandpass SynthDef from lib/00-defs.scd, then sniff the master bus
// for two seconds and report peak / RMS amplitude.
//
// Run with the bundled SC:
//   /Applications/SuperCollider.app/Contents/MacOS/sclang scripts/diag-audio.scd
//
// Exit code 0; output is the amplitude readings.

(
var scriptDir = PathName(thisProcess.nowExecutingPath).parentPath;
var root      = PathName(scriptDir).parentPath;
var libDir    = root +/+ "lib";
var defsPath  = libDir +/+ "00-defs.scd";

s.options.numInputBusChannels = 0;
s.options.numOutputBusChannels = 2;

s.waitForBoot({
	var noiseBus, fInBus, fOutBus, masterL, masterR;
	var grpSource, grpEdge, grpInternal, grpMaster;
	var peakL = 0, peakR = 0;
	var sumSqL = 0, sumSqR = 0, samples = 0;
	var listener;

	defsPath.load;
	s.sync;

	"--- diag-audio: SynthDefs loaded ---".postln;

	noiseBus = Bus.audio(s, 1);
	fInBus   = Bus.audio(s, 1);
	fOutBus  = Bus.audio(s, 1);
	masterL  = Bus.audio(s, 1);
	masterR  = Bus.audio(s, 1);

	// Mirror the runtime group ordering so the test actually exercises the
	// new edge-as-synth architecture: source -> edges -> internal -> master.
	grpSource   = Group.new(s);
	grpEdge     = Group.after(grpSource);
	grpInternal = Group.after(grpEdge);
	grpMaster   = Group.after(grpInternal);

	// Meter SynthDef: taps master buses, reports peak / RMS to sclang.
	SynthDef(\diagMeter, { |inBusL, inBusR|
		var l = In.ar(inBusL, 1);
		var r = In.ar(inBusR, 1);
		var pL = Peak.ar(l, Impulse.kr(10)).lag(0.05);
		var pR = Peak.ar(r, Impulse.kr(10)).lag(0.05);
		var rmsL = RunningSum.rms(l, 2048);
		var rmsR = RunningSum.rms(r, 2048);
		SendReply.kr(Impulse.kr(10), '/diagMeter', [pL, pR, rmsL, rmsR]);
	}).add;
	s.sync;

	// Source
	Synth(\fbNoise, [\outBus, noiseBus, \amp, 0.05], grpSource);

	// Edges:  noise -> f1   and   f1 -> masterL, f1 -> masterR
	Synth(\fbEdge, [\inBus, noiseBus, \outBus, fInBus,  \gain, 0.8], grpEdge);
	Synth(\fbEdge, [\inBus, fOutBus,  \outBus, masterL, \gain, 0.4], grpEdge);
	Synth(\fbEdge, [\inBus, fOutBus,  \outBus, masterR, \gain, 0.4], grpEdge);

	// Filter (reads from pre-summed input bus, writes to output bus)
	Synth(\fbBandpass, [
		\inBus, fInBus, \outBus, fOutBus,
		\freq, 440, \rq, 0.05, \slope, 2, \amp, 0.7, \fold, 0
	], grpInternal);

	// Master safety chain (also writes hardware so we can listen too)
	Synth(\fbMasterOut, [\inBusL, masterL, \inBusR, masterR], grpMaster);

	// Meter at the very end of the chain
	Synth(\diagMeter, [\inBusL, masterL, \inBusR, masterR], target: grpMaster, addAction: \addToTail);

	listener = OSCFunc({ |msg|
		var pL = msg[3], pR = msg[4], rL = msg[5], rR = msg[6];
		if (pL > peakL) { peakL = pL };
		if (pR > peakR) { peakR = pR };
		sumSqL = sumSqL + (rL * rL);
		sumSqR = sumSqR + (rR * rR);
		samples = samples + 1;
	}, '/diagMeter');

	"--- diag-audio: measuring for 2.5 s... ---".postln;

	SystemClock.sched(2.5, {
		var avgRmsL = (sumSqL / samples.max(1)).sqrt;
		var avgRmsR = (sumSqR / samples.max(1)).sqrt;
		"".postln;
		"--- diag-audio: results ---".postln;
		"  peak  L = %  R = %".format(peakL.round(0.0001), peakR.round(0.0001)).postln;
		"  rms   L = %  R = %".format(avgRmsL.round(0.0001), avgRmsR.round(0.0001)).postln;
		"  samples = %".format(samples).postln;
		if (peakL < 0.001 and: { peakR < 0.001 }) {
			"  >>> VERDICT: silent.  the SynthDef is broken.".postln;
		} {
			"  >>> VERDICT: audio is flowing through the SynthDef.".postln;
		};
		listener.free;
		s.quit;
		0.exit;
		nil;
	});

	nil;
});
)
