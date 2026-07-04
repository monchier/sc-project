// When ./run.sh runs in Terminal, that is a *different* sclang than the SC IDE.
// In the IDE, ~grainSynth is nil and ~grainSynth.set does nothing.
// Evaluate this file in the IDE (after ./run.sh is running), set the port to match
// the "LANGUAGE port" line from the terminal log, then use the helpers below.

(
~grainRemoteLangPort = 57120; // ← change if your log shows another language port
~grainRemote = NetAddr("127.0.0.1", ~grainRemoteLangPort);
~grainDurRemote = { |v| ~grainRemote.sendMsg("/grain/grainDur", v.asFloat) };
~grainDensityRemote = { |v| ~grainRemote.sendMsg("/grain/density", v.asFloat) };
~grainRateRemote = { |v| ~grainRemote.sendMsg("/grain/rate", v.asFloat) };
"".postln;
"IDE → terminal sclang on port % (UDP). Examples:".format(~grainRemoteLangPort).postln;
"    ~grainDurRemote.(0.15);".postln;
"    ~grainDensityRemote.(40);".postln;
"    ~grainRateRemote.(1.2);".postln;
)
