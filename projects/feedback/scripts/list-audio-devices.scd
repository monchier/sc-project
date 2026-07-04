// List CoreAudio devices visible to scsynth. Prints input and output devices
// separately so it's easy to spot a freshly-plugged interface.
//
// Run:  /Applications/SuperCollider.app/Contents/MacOS/sclang \
//         projects/feedback/scripts/list-audio-devices.scd

(
"--- Output devices ---".postln;
ServerOptions.outDevices.do({ |d, i| "  [%]  %".format(i, d).postln });
"".postln;
"--- Input devices ---".postln;
ServerOptions.inDevices.do({ |d, i| "  [%]  %".format(i, d).postln });
"".postln;
"--- All devices ---".postln;
ServerOptions.devices.do({ |d, i| "  [%]  %".format(i, d).postln });
0.exit;
)
