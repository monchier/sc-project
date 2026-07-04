// Entry: boot server, load lib, keep process alive for audio (Ctrl+C to quit).
//
// "matrix" is a connection-matrix resonator bank. N modal resonator nodes
// (DynKlank partial bank + wavefolder) are always running; a toggle matrix
// decides which node feeds which (plus noise excitation and stereo taps).
// Establish connections in the matrix UI, strike or excite nodes, then
// sweep the global resonator macros.
(
var root = PathName(thisProcess.nowExecutingPath).parentPath;
var libDir = root +/+ "lib";

s.options.numInputBusChannels = 0;
s.options.numOutputBusChannels = 2;

// Auto-detect a preferred external audio interface. The first entry in
// ~mxPreferredOutDevices that's currently visible to CoreAudio wins;
// otherwise we leave s.options.outDevice nil and macOS picks the system
// default. Override via env var MX_OUT_DEVICE to force a specific name
// (e.g. MX_OUT_DEVICE="MacBook Air Speakers" ./run.sh matrix).
//
// NB: must use .detect { |d| d == name } rather than .includes(name) --
// Array:includes uses identity (===) and two equal-content Strings are not
// the same object in sclang, so .includes(stringLiteral) always returns false.
~mxPreferredOutDevices = ["UltraLite-mk5"];
~mxEnvOutDevice        = "MX_OUT_DEVICE".getenv;
~mxAvailableOut        = ServerOptions.outDevices;
~mxChosenOut = if (~mxEnvOutDevice.notNil and: { ~mxEnvOutDevice.size > 0 }) {
	~mxEnvOutDevice
} {
	~mxPreferredOutDevices.detect({ |p|
		~mxAvailableOut.detect({ |d| d == p }).notNil
	});
};
if (~mxChosenOut.notNil) {
	s.options.outDevice = ~mxChosenOut;
	"--- audio out: pinned to '%' ---".format(~mxChosenOut).postln;
} {
	"--- audio out: macOS system default (no preferred device connected) ---".postln;
	("    visible devices: " ++ ~mxAvailableOut).postln;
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
			"--- Matrix resonator bank loaded from % ---".format(root).postln;
			"--- ~mx holds the running bank. Toggle edges with the matrix UI or ~setEdge. ---".postln;
			"--- ~mxPanic.value frees everything. Running (Ctrl+C to quit). ---".postln;
		};
		nil;
	});
});

// Without a running routine, sclang would exit immediately after scheduling waitForBoot.
fork {
	inf.do { 1.wait };
};
)
