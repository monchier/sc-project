// Entry: boot server, load lib, keep process alive for audio (Ctrl+C to quit).
(
var root = PathName(thisProcess.nowExecutingPath).parentPath;
var grainPath = root +/+ "lib" +/+ "grainLooper.scd";
var oscPath = root +/+ "lib" +/+ "oscControls.scd";

// CLI-friendly defaults: avoid input/output SR mismatch on many macOS setups.
// When you record or live-loop from the mic, raise inputs and pick a matching SR/device.
s.options.numInputBusChannels = 0;
s.options.numOutputBusChannels = 2;
// Force output to the laptop speakers (ignore Bluetooth / external default).
// Comment out (or change) this line to follow the macOS default again.
s.options.outDevice = "MacBook Air Speakers";

s.waitForBoot({
	// ~0.45s 440 Hz beep: confirms output device / levels before grains start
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
			grainPath.load;
			oscPath.load;
			"".postln;
			"--- Grain looper project: loaded from % ---".format(grainPath).postln;
			"--- Running (Ctrl+C to quit). ---".postln;
			"--- IDE console + this Terminal? Load lib/remoteFromIDE.scd in the IDE (see osc log above for port). ---".postln;
		};
		nil;
	});
});

// Without a running routine, sclang would exit immediately after scheduling waitForBoot.
fork {
	inf.do { 1.wait };
};
)
