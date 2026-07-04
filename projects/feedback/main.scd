// Entry: boot server, load lib, keep process alive for audio (Ctrl+C to quit).
(
var root = PathName(thisProcess.nowExecutingPath).parentPath;
var libDir = root +/+ "lib";

s.options.numInputBusChannels = 0;
s.options.numOutputBusChannels = 2;

// Auto-detect a preferred external audio interface. The first entry in
// ~fbPreferredOutDevices that's currently visible to CoreAudio wins;
// otherwise we leave s.options.outDevice nil and macOS picks the system
// default. Override via env var FB_OUT_DEVICE to force a specific name
// (e.g. FB_OUT_DEVICE="MacBook Air Speakers" ./run.sh feedback).
//
// NB: must use .detect { |d| d == name } rather than .includes(name) --
// Array:includes uses identity (===) and two equal-content Strings are not
// the same object in sclang, so .includes(stringLiteral) always returns
// false. Symbols would also work but device names come from CoreAudio as
// Strings, so we keep them as Strings everywhere.
~fbPreferredOutDevices = ["UltraLite-mk5"];
~fbEnvOutDevice        = "FB_OUT_DEVICE".getenv;
~fbAvailableOut        = ServerOptions.outDevices;
~fbChosenOut = if (~fbEnvOutDevice.notNil and: { ~fbEnvOutDevice.size > 0 }) {
	~fbEnvOutDevice
} {
	~fbPreferredOutDevices.detect({ |p|
		~fbAvailableOut.detect({ |d| d == p }).notNil
	});
};
if (~fbChosenOut.notNil) {
	s.options.outDevice = ~fbChosenOut;
	"--- audio out: pinned to '%' ---".format(~fbChosenOut).postln;
} {
	"--- audio out: macOS system default (no preferred device connected) ---".postln;
	("    visible devices: " ++ ~fbAvailableOut).postln;
};

s.waitForBoot({
	// ~0.45s 440 Hz beep: confirms output device / levels before your code runs
	{
		Out.ar(0,
			SinOsc.ar([440, 440])
			* EnvGen.kr(Env.perc(0.001, 0.45), doneAction: 2)
			* 0.22
		);
	}.play;

	// load runs in a Routine so lib code can call s.sync (SystemClock callbacks cannot yield).
	SystemClock.sched(0.55, {
		fork {
			// Load every .scd in lib/ in deterministic (lexical) order so 00- < 10- < 20- prefixes work.
			PathName(libDir).files
				.select({ |f| f.extension == "scd" })
				.sort({ |a, b| a.fileName < b.fileName })
				.do({ |f| f.fullPath.load });
			"".postln;
			"--- Feedback grid loaded from % ---".format(root).postln;
			"--- ~grid holds the running topology. Call ~panic.value to free everything. ---".postln;
			"--- Running (Ctrl+C to quit). ---".postln;
		};
		nil;
	});
});

// Without a running routine, sclang would exit immediately after scheduling waitForBoot.
fork {
	inf.do { 1.wait };
};
)
