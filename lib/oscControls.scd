// Remote control via OSC (works while sclang runs from ./run.sh — no SC IDE needed).
// Send UDP to 127.0.0.1:<langPort> (printed below). Float payload = msg[1].
//
//   /grain/grainDur   — grain length in seconds (e.g. 0.02 … 0.3)
//   /grain/density    — average grains per second (Dust; e.g. 4 … 80)
//   /grain/rate       — buffer playback rate inside each grain (1 = original pitch/speed)
//
// Other good options not wired here yet: MIDI (MIDIdef.cc), TouchOSC, Open Stage Control,
// or Qt GUI (GUI.qt) if you launch sclang with GUI support.

(
var bind = { |param, minVal, maxVal|
	var path = "/grain/" ++ param.asString;
	OSCdef(("osc_grain_" ++ param.asString).asSymbol, { |msg|
		var v = msg[1];
		if (v.notNil and: { ~grainSynth.notNil }) {
			~grainSynth.set(param, v.asFloat.clip(minVal, maxVal));
		};
	}, path);
};

bind.(\grainDur, 0.005, 0.5);
bind.(\density, 0.5, 200);
bind.(\rate, 0.125, 8);

"".postln;
"--- OSC grain controls (UDP) ---".postln;
"!!! Send to the LANGUAGE port below — NOT the scsynth/server port !!!".postln;
"    (If you use port % you get: FAILURE IN SERVER … Command not found)".format(s.addr.port).postln;
"SEND OSC HERE:".postln;
"    host: 127.0.0.1  port: %  (sclang / OSCdef — this one)".format(NetAddr.langPort).postln;
"    /grain/grainDur  <float>".postln;
"    /grain/density   <float>".postln;
"    /grain/rate      <float>".postln;
"--- From another sclang (e.g. second terminal: sclang -i): ---".postln;
"    n = NetAddr(\"127.0.0.1\", %); n.sendMsg(\"/grain/grainDur\", 0.12);".format(NetAddr.langPort).postln;
"--- SC IDE + ./run.sh together? ---".postln;
"    The IDE is a different process: ~grainSynth.set here has no effect.".postln;
"    In the IDE, load lib/remoteFromIDE.scd (set ~grainRemoteLangPort), then ~grainDurRemote.(0.12);".postln;
"--- Or run main.scd from the IDE only (no Terminal) — then ~grainSynth.set works after you see 'Granulator running'. ---".postln;
)
