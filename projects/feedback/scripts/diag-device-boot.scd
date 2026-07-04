// Boot test: pin the same audio device main.scd would pick, boot scsynth,
// play a brief stereo test tone (1 s, 440 Hz on L / 660 Hz on R), and
// report success or failure. Useful for verifying that a freshly-plugged
// audio interface actually accepts scsynth's sample rate / block size.
//
// Run:  /Applications/SuperCollider.app/Contents/MacOS/sclang \
//         projects/feedback/scripts/diag-device-boot.scd

(
~fbPreferredOutDevices = ["UltraLite-mk5"];
~fbAvailableOut = ServerOptions.outDevices;
~fbChosenOut = "FB_OUT_DEVICE".getenv;
if (~fbChosenOut.isNil or: { ~fbChosenOut.size == 0 }) {
	~fbChosenOut = ~fbPreferredOutDevices.detect({ |p|
		~fbAvailableOut.detect({ |d| d == p }).notNil
	});
};

if (~fbChosenOut.notNil) {
	s.options.outDevice = ~fbChosenOut;
	"--- diag-device-boot: pinning to '%' ---".format(~fbChosenOut).postln;
} {
	"--- diag-device-boot: no preferred device found; using system default ---".postln;
};
s.options.numInputBusChannels  = 0;
s.options.numOutputBusChannels = 2;

s.waitForBoot({
	"--- diag-device-boot: scsynth booted on '%' ---".format(
		s.options.outDevice ? "system default"
	).postln;

	{
		Out.ar(0, [
			SinOsc.ar(440) * EnvGen.kr(Env.perc(0.01, 1.0), doneAction: 0) * 0.2,
			SinOsc.ar(660) * EnvGen.kr(Env.perc(0.01, 1.0), doneAction: 2) * 0.2
		]);
	}.play;

	SystemClock.sched(1.5, {
		"--- diag-device-boot: tone played; if you heard L=440Hz, R=660Hz the device is working ---".postln;
		s.quit;
		SystemClock.sched(0.3, { 0.exit; nil });
		nil;
	});
	nil;
});
)
