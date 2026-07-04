// Default scene: build the resonator bank with an EMPTY matrix.
//
// Nothing is connected at boot, so the bank is silent until you toggle
// cells in the matrix UI (or call ~setEdge from the REPL). The intended
// flow is: establish connections, then sweep the global macros.
//
// Set ~mxNumNodes / ~mxBaseFreq / ~mxSpreadOct before this file loads to
// change the bank size or tuning.

(
~mxNumNodes  = ~mxNumNodes  ? 6;
~mxBaseFreq  = ~mxBaseFreq  ? 65;   // lowest node, ~C2
~mxSpreadOct = ~mxSpreadOct ? 3;    // nodes span this many octaves

~buildMatrix.(~mxNumNodes, ~mxBaseFreq, ~mxSpreadOct);

"".postln;
"--- 20-scene.scd: matrix is EMPTY -- toggle cells to make sound ---".postln;
"  Quick start from the REPL:".postln;
"    ~setEdge.(\\noise, \\n1, true);   // excite node 1".postln;
"    ~setEdge.(\\n1, \\n2, true);      // n1 -> n2".postln;
"    ~setEdge.(\\n2, \\outL, true);    // n2 -> left out".postln;
"    ~setEdge.(\\n1, \\outR, true);    // n1 -> right out".postln;
"  Then sweep macros (or use the UI sliders):".postln;
"    ~setAllNodes.(\\foldBaseline, 2);  // crank the wavefolder".postln;
"    ~setSpread.(0);                    // collapse all nodes to one pitch".postln;
"    ~setMotion.(0.5);                  // bring the bank alive".postln;
"  Clear / reset:".postln;
"    ~clearMatrix.value;  ~resetMacros.value;  ~mxPanic.value".postln;
)
