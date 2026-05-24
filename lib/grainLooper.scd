// Granular layer: SynthDefs + buffer from disk (mono slice of file for GrainBuf).

(
var inputPath;
// Default: AIFF (Buffer.read supports it). Override: ~grainInputPath = "/path/to/file";
// For m4a, run scripts/prepare-grain-audio.sh and point ~grainInputPath at audio/grain-input.wav.
inputPath = ~grainInputPath ? "/Users/monchier/Music/Exported Music/Autumn Leaves 2:18:2026.aif";

// --- SynthDefs ---------------------------------------------------------------
SynthDef(\grainScratch, {
	arg out = 0, bufnum, density = 24, grainDur = 0.06, rate = 1,
		posRand = 0.35, amp = 0.35;
	var trig = Dust.ar(density);
	// GrainBuf expects pos in 0..1 (buffer start..end), not sample index.
	var pos01 = LFNoise1.kr(0.4).range(posRand * 0.5, 1 - (posRand * 0.5));
	var pan = LFNoise2.kr(0.3);
	// No gate / doneAction:2 here — synth runs until you quit sclang (Ctrl+C).
	// Order is: … pos, interp, pan, envbufnum, maxGrains (see GrainUGens.sc).
	var sig = GrainBuf.ar(
		numChannels: 2,
		trigger: trig,
		dur: grainDur,
		sndbuf: bufnum,
		rate: rate,
		pos: pos01,
		interp: 4,
		pan: pan,
		envbufnum: -1,
		maxGrains: 512
	);
	Out.ar(out, sig * amp);
}).add;

// Ensure the def exists on the server before we instantiate (otherwise synth is silent / fails).
s.sync;

// --- Audio file → mono buffer (channel 0; GrainBuf expects mono) ------------
if (~grainBuf.notNil) { ~grainBuf.free };
~grainBuf = Buffer.readChannel(s, inputPath, channels: [0], action: { |buf|
	if (buf.numFrames == 0) {
		"!!! Buffer.readChannel failed (0 frames). Path: %".format(inputPath).postln;
		"!!! Run: ./scripts/prepare-grain-audio.sh  (or set ~grainInputPath to a WAV/AIFF).".postln;
	} {
		if (~grainSynth.notNil) { ~grainSynth.free };
		~grainSynth = Synth(\grainScratch, [
			\bufnum, buf,
			\density, 18,
			\grainDur, 0.07,
			\rate, 1,
			\posRand, 0.4,
			\amp, 0.45
		]);
		"--- Granulator running (% frames from %) ---".format(buf.numFrames, inputPath).postln;
		"--- Tweak via OSC (lib/oscControls.scd) or ~grainSynth.set / remoteFromIDE ---".postln;
	};
});
)
