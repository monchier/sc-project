// Entry: boot server, load lib, keep process alive for audio (Ctrl+C to quit).
(
var root = PathName(thisProcess.nowExecutingPath).parentPath;
var libDir = root +/+ "lib";

s.options.numInputBusChannels = 0;
s.options.numOutputBusChannels = 2;
// Force output to the laptop speakers (ignore Bluetooth / external default).
// Comment out (or change) this line to follow the macOS default again.
s.options.outDevice = "MacBook Air Speakers";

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
			"--- Project loaded from % ---".format(root).postln;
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
