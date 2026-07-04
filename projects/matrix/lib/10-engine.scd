// Engine for the matrix resonator bank.
//
// Builds a FIXED set of resonator nodes plus a persistent \mxEdge synth
// for every possible directed connection. Nothing is freed or rebuilt
// while you patch: toggling a matrix cell just ramps that edge's gain
// between 0 (off) and its category "on gain".
//
// The connection matrix:
//   rows  (sources)      = [ \noise, \n1, \n2, ..., \nN ]
//   cols  (destinations) = [ \n1, \n2, ..., \nN, \outL, \outR ]
// The interior N x N block is the directed node graph. The \noise row
// is excitation routing; the \outL / \outR columns are stereo taps.
// Node self-cells (ni -> ni) are intentionally excluded (no direct
// self-loops; route a node through another node for feedback instead).
//
// Public API:
//   ~buildMatrix.(numNodes, baseFreq, spreadOct)   -- (re)build the bank.
//   ~setEdge.(src, dst, onBool)                     -- patch one cell.
//   ~toggleEdge.(src, dst)                          -- flip one cell.
//   ~isEdgeOn.(src, dst)                            -- query a cell.
//   ~clearMatrix.value                              -- all edges off.
//   ~setAllNodes.(key, val) / ~setAllEdges.(key, val)
//   ~setSpread.(s) / ~setMotion.(amt) / ~resetMacros.value
//   ~mxPanic.value                                  -- free everything.
//
// State lives in the ~mx Event (see bottom of ~buildMatrix).

~mxAllocatedBuses  = ~mxAllocatedBuses  ? [];
~mxAllocatedGroups = ~mxAllocatedGroups ? [];

// Strike envelope config (shared by all strike buttons). Defaults give a
// "regular pulse": short attack, ~quarter-second exponential decay. The UI
// (or REPL) can retune these live; the next strike picks up the new values.
//   ~mxStrikeAmp   - burst level.
//   ~mxStrikeAtk   - attack time (s).
//   ~mxStrikeDcy   - decay time (s).
//   ~mxStrikeCurve - envelope curvature: 0 = linear, <0 = exp, >0 = log.
//   ~mxStrikeType  - exciter: 0 = noise, 1 = click, 2 = dust.
~mxStrikeAmp   = ~mxStrikeAmp   ? 0.6;
~mxStrikeAtk   = ~mxStrikeAtk   ? 0.003;
~mxStrikeDcy   = ~mxStrikeDcy   ? 0.25;
~mxStrikeCurve = ~mxStrikeCurve ? -4;
~mxStrikeType  = ~mxStrikeType  ? 0;

~mxPanic = {
	if (~mx.notNil or: { ~mxAllocatedGroups.notEmpty }) {
		~mxAllocatedGroups.do({ |g| g.freeAll; g.free });
		~mxAllocatedBuses.do(_.free);
		~mxAllocatedGroups = [];
		~mxAllocatedBuses = [];
		~mx = nil;
		"--- ~mxPanic: bank torn down ---".postln;
	} {
		"--- ~mxPanic: nothing to tear down ---".postln;
	};
};

// The "on gain" for a freshly toggled-on edge depends on its category so
// that excitation, node-to-node feedback, and output taps sit at sane
// relative levels out of the box. The global "edge gain" macro scales
// all of these together afterwards.
~mxOnGainFor = { |src, dst|
	if ((dst == \outL) or: { dst == \outR }) {
		0.6                              // node / noise -> output tap
	} {
		if (src == \noise) { 0.5 }       // noise -> node (excitation)
		{ 0.45 }                         // node -> node (feedback)
	};
};

// --- ~buildMatrix --------------------------------------------------------
~buildMatrix = { |numNodes = 6, baseFreq = 65, spreadOct = 3|
	var nodeMap = ();
	var nodeIds, srcIds, dstIds;
	var grpSource, grpEdge, grpInternal, grpMaster;
	var noiseBus, masterL, masterR;
	var freqs, decays, inharms, brights, folds;
	var freqMean, decayMean, inharmMean, brightMean, foldMean;
	var edgeMap = ();
	var edgeCount = 0;

	~mxPanic.value;

	if (numNodes < 1) { Error("~buildMatrix needs numNodes >= 1").throw };

	nodeIds = numNodes.collect({ |i| ("n" ++ (i + 1)).asSymbol });
	srcIds  = [\noise] ++ nodeIds;
	dstIds  = nodeIds ++ [\outL, \outR];

	// Per-node base parameters, spread so the macros have something to
	// interpolate. freq is geometric across `spreadOct` octaves from
	// baseFreq. Modal params get mild deterministic variation:
	//   decay  - lower nodes ring longer (lush bass), upper shorter.
	//   inharm - lower nodes more harmonic (woody), upper more metallic.
	//   bright - upper nodes slightly brighter.
	//   fold   - starts at 0 (waveshaper off until the fold macro raises it).
	freqs   = numNodes.collect({ |i| baseFreq * (2 ** (i * spreadOct / max(1, numNodes - 1))) });
	decays  = numNodes.collect({ |i| 2.4 * (2 ** (i * -0.28)) });
	inharms = numNodes.collect({ |i| 0.18 + (0.42 * i / max(1, numNodes - 1)) });
	brights = numNodes.collect({ |i| 0.30 + (0.30 * i / max(1, numNodes - 1)) });
	folds   = numNodes.collect({ 0 });

	freqMean   = (freqs.collect({ |f| f.log }).sum / numNodes).exp;
	decayMean  = (decays.collect({ |d| d.log }).sum / numNodes).exp;
	inharmMean = inharms.sum / numNodes;
	brightMean = brights.sum / numNodes;
	foldMean   = folds.sum / numNodes;

	// Execution-order groups (source -> edges -> nodes -> master).
	grpSource   = Group.new(s);
	grpEdge     = Group.after(grpSource);
	grpInternal = Group.after(grpEdge);
	grpMaster   = Group.after(grpInternal);
	~mxAllocatedGroups = [grpSource, grpEdge, grpInternal, grpMaster];

	// Buses.
	noiseBus = Bus.audio(s, 1);
	masterL  = Bus.audio(s, 1);
	masterR  = Bus.audio(s, 1);
	~mxAllocatedBuses = ~mxAllocatedBuses ++ [noiseBus, masterL, masterR];

	nodeMap[\noise] = (id: \noise, type: \source, outBus: noiseBus);
	nodeMap[\outL]  = (id: \outL,  type: \sink,   inBus: masterL);
	nodeMap[\outR]  = (id: \outR,  type: \sink,   inBus: masterR);

	// Node buses + entries.
	nodeIds.do({ |id, i|
		var inB  = Bus.audio(s, 1);
		var outB = Bus.audio(s, 1);
		~mxAllocatedBuses = ~mxAllocatedBuses ++ [inB, outB];
		nodeMap[id] = (
			id: id, type: \node, index: i,
			inBus: inB, outBus: outB,
			freq: freqs[i], decay: decays[i],
			inharm: inharms[i], bright: brights[i], fold: folds[i]
		);
	});

	// Source.
	Synth(\mxNoise, [\outBus, noiseBus, \amp, 0.05], grpSource);

	// Nodes. Distinct LFO rates per node so the motion macro produces
	// organic, non-phase-locked movement. freq LFO is a gentle sine
	// (vibrato), inharm + fold LFOs are smooth random ramps (shimmer /
	// timbral drift). Depths start at 0; ~setMotion raises them.
	nodeIds.do({ |id, i|
		var entry = nodeMap[id];
		var synth = Synth(\mxNode, [
			\inBus,          entry[\inBus],
			\outBus,         entry[\outBus],
			\freq,           entry[\freq],
			\decay,          entry[\decay],
			\inharm,         entry[\inharm],
			\bright,         entry[\bright],
			\amp,            0.4,
			\fold,           entry[\fold],
			\freqBaseline,   1, \freqSpread,   1,
			\decayBaseline,  1, \decaySpread,  1,
			\inharmBaseline, 0, \inharmSpread, 1,
			\brightBaseline, 0, \brightSpread, 1,
			\foldBaseline,   0, \foldSpread,   1,
			\freqMean,       freqMean,
			\decayMean,      decayMean,
			\inharmMean,     inharmMean,
			\brightMean,     brightMean,
			\foldMean,       foldMean,
			\freqLfoRate,    0.06 * (2 ** (i * 0.45)),
			\freqLfoShape,   0,
			\freqLfoDepth,   0,
			\inharmLfoRate,  0.03 * (2 ** (i * 0.5)),
			\inharmLfoShape, 4,
			\inharmLfoDepth, 0,
			\foldLfoRate,    0.04 * (2 ** (i * 0.55)),
			\foldLfoShape,   4,
			\foldLfoDepth,   0
		], grpInternal);
		entry[\synth] = synth;
	});

	// Edges: one persistent \mxEdge per (src, dst), gain 0 (off). Skip
	// node self-cells. gainMean / gainBaseline are 0 so the global edge
	// macro (\gainSpread) is a clean multiplier on the toggled gain.
	srcIds.do({ |src|
		edgeMap[src] = ();
		dstIds.do({ |dst|
			var srcOutBus, dstInBus, synth, onGain;
			if (src != dst) {
				srcOutBus = nodeMap[src][\outBus];
				dstInBus  = nodeMap[dst][\inBus];
				onGain    = ~mxOnGainFor.(src, dst);
				synth = Synth(\mxEdge, [
					\inBus,    srcOutBus,
					\outBus,   dstInBus,
					\gain,     0,
					\gainMean, 0,
					\gainBaseline, 0,
					\gainSpread,   1,
					\gainLfoRate,  0.1,
					\gainLfoDepth, 0,
					\gainLfoShape, 0
				], grpEdge);
				edgeMap[src][dst] = (
					src: src, dst: dst,
					synth: synth, onGain: onGain, on: false
				);
				edgeCount = edgeCount + 1;
			};
		});
	});

	// Master out.
	Synth(\mxMasterOut, [\inBusL, masterL, \inBusR, masterR, \amp, 0.9], grpMaster);

	~mx = (
		nodes: nodeMap, nodeIds: nodeIds, srcIds: srcIds, dstIds: dstIds,
		edges: edgeMap, masterL: masterL, masterR: masterR,
		groups: ~mxAllocatedGroups,
		means: (freq: freqMean, decay: decayMean,
			inharm: inharmMean, bright: brightMean, fold: foldMean)
	);

	"--- ~buildMatrix: % nodes, % edges (all off) ---".format(numNodes, edgeCount).postln;
	"--- node freqs (Hz): % ---".format(freqs.collect({ |f| f.round(0.1) })).postln;
	"--- means: freq=% decay=% inharm=% bright=% fold=% ---".format(
		freqMean.round(0.1), decayMean.round(0.01),
		inharmMean.round(0.01), brightMean.round(0.01), foldMean.round(0.01)).postln;
	~mx;
};

// --- Edge patching -------------------------------------------------------
// Set one edge on/off. Ramps gain (the \mxEdge synth lags it ~80 ms).
~setEdge = { |src, dst, on = true|
	var rec;
	if (~mx.isNil) { "~setEdge: no bank built".warn; nil } {
		rec = (~mx[\edges][src]) !? { |row| row[dst] };
		if (rec.isNil) {
			"~setEdge: no edge % -> %".format(src, dst).warn;
		} {
			rec[\on] = on;
			rec[\synth].set(\gain, if (on) { rec[\onGain] } { 0 });
		};
		on
	};
};

~toggleEdge = { |src, dst|
	var rec = (~mx !? { (~mx[\edges][src]) !? { |row| row[dst] } });
	if (rec.notNil) { ~setEdge.(src, dst, rec[\on].not) } { nil };
};

~isEdgeOn = { |src, dst|
	var rec = (~mx !? { (~mx[\edges][src]) !? { |row| row[dst] } });
	if (rec.notNil) { rec[\on] } { false };
};

// All edges off (matrix back to empty).
~clearMatrix = {
	if (~mx.notNil) {
		~mx[\srcIds].do({ |src|
			~mx[\dstIds].do({ |dst|
				var rec = (~mx[\edges][src]) !? { |row| row[dst] };
				if (rec.notNil and: { rec[\on] }) { ~setEdge.(src, dst, false) };
			});
		});
		"--- ~clearMatrix: all edges off ---".postln;
	};
};

// --- Strikes -------------------------------------------------------------
// Fire a one-shot percussive excitation into a node's input. The transient
// \mxStrike synth lives in grpEdge (so it writes the node's input bus
// before grpInternal reads it) and frees itself when the envelope ends.
// Reads the shared ~mxStrike* config at trigger time.
~strike = { |nodeId|
	var entry, grpEdge;
	if (~mx.isNil) { "~strike: no bank built".warn; nil } {
		entry = ~mx[\nodes][nodeId];
		if (entry.isNil or: { entry[\type] != \node }) {
			"~strike: % is not a strikeable node".format(nodeId).warn;
			nil
		} {
			grpEdge = ~mx[\groups][1];
			Synth(\mxStrike, [
				\outBus, entry[\inBus],
				\amp,    ~mxStrikeAmp,
				\atk,    ~mxStrikeAtk,
				\dcy,    ~mxStrikeDcy,
				\curve,  ~mxStrikeCurve,
				\type,   ~mxStrikeType
			], grpEdge);
			nodeId
		};
	};
};

// Strike every node at once.
~strikeAll = {
	if (~mx.notNil) { ~mx[\nodeIds].do({ |id| ~strike.(id) }) };
};

// --- Macro broadcasters --------------------------------------------------
~mxNodeSynths = {
	if (~mx.isNil) { [] } {
		~mx[\nodeIds].collect({ |id| ~mx[\nodes][id][\synth] }).reject(_.isNil)
	};
};

~mxEdgeSynths = {
	var out = [];
	if (~mx.notNil) {
		~mx[\srcIds].do({ |src|
			~mx[\dstIds].do({ |dst|
				var rec = (~mx[\edges][src]) !? { |row| row[dst] };
				if (rec.notNil) { out = out.add(rec[\synth]) };
			});
		});
	};
	out.reject(_.isNil)
};

~setAllNodes = { |key, val| ~mxNodeSynths.value.do({ |syn| syn.set(key, val) }) };
~setAllEdges = { |key, val| ~mxEdgeSynths.value.do({ |syn| syn.set(key, val) }) };

// Spread: collapse (0) / expand (>1) every node param around the bank mean.
~setSpread = { |spread = 1|
	~setAllNodes.(\freqSpread,   spread);
	~setAllNodes.(\decaySpread,  spread);
	~setAllNodes.(\inharmSpread, spread);
	~setAllNodes.(\brightSpread, spread);
	~setAllNodes.(\foldSpread,   spread);
};

// Motion: one knob (0..1) that brings the static bank alive by raising
// the freq (vibrato) + inharm (shimmer) + fold (drift) LFO depths on
// every node together.
~setMotion = { |amt = 0|
	var a = amt.clip(0, 1);
	~setAllNodes.(\freqLfoDepth,   a * 0.25);
	~setAllNodes.(\inharmLfoDepth, a * 0.5);
	~setAllNodes.(\foldLfoDepth,   a * 1.2);
};

// Reset every macro back to identity (does NOT touch matrix connections).
~resetMacros = {
	~setAllNodes.(\freqBaseline,   1);
	~setAllNodes.(\decayBaseline,  1);
	~setAllNodes.(\inharmBaseline, 0);
	~setAllNodes.(\brightBaseline, 0);
	~setAllNodes.(\foldBaseline,   0);
	~setSpread.(1);
	~setMotion.(0);
	~setAllNodes.(\lfoRateScale, 1);
	~setAllNodes.(\lfoDepthScale, 1);
	~setAllEdges.(\gainSpread,   1);
	~setAllEdges.(\lfoRateScale, 1);
	~setAllEdges.(\lfoDepthScale, 1);
	"--- ~resetMacros: macros back to identity (connections unchanged) ---".postln;
};

"--- 10-engine.scd: ~buildMatrix / ~setEdge / ~toggleEdge / ~clearMatrix / ~strike / ~strikeAll / ~setAllNodes / ~setAllEdges / ~setSpread / ~setMotion / ~resetMacros / ~mxPanic ready ---".postln;
