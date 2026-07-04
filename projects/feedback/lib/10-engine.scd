// Graph engine: build and tear down topologies of filters, mixers, and
// multipliers, with first-class \fbEdge synths between every pair.
//
// Graph model:
//   - Nodes are Events with at least \id and \type.
//     \type values: \filter, \mixer, \mult.
//   - Edges are [srcId, dstId, gain] triples, OR optionally a 4-element
//     [srcId, dstId, gain, opts] where opts is an Event with any of:
//       \gainLfoRate, \gainLfoDepth, \gainLfoShape  -- LFO on edge gain
//       \port                                       -- \audio (default) or \fm
//     The 3-tuple form is fully backwards-compatible and equivalent to
//     opts = (). Port `\fm` is only valid when the destination is a filter
//     and routes the edge into the filter's audio-rate FM input bus.
//   - Built-in source: \noise.
//   - Built-in sinks:  \outL, \outR.
//
// Wiring rules (validated at build time):
//   - filter      : 1..N incoming AUDIO edges (all summed into a single
//                   audio input bus); 0..N incoming FM edges (each
//                   summed into the filter's fmInBus). The ring
//                   topology relies on this: f1 has both fN -> f1 and
//                   noise -> f1 audio edges.
//   - mixer       : 1..16 incoming edges (sums via additive \fbEdge writes).
//   - mult        : 2..8 incoming edges (multiplies; each edge has own bus).
//   - outL/outR   : 1..N incoming edges (sums via additive \fbEdge writes).
//   - noise       : 0 incoming edges; emits PinkNoise.
//   - FM edges    : destination must be a filter; not allowed into mixer,
//                   mult, or sink nodes.
//
// Public API:
//   ~makeGrid.(nodes, edges) -> Event with \nodes, \nodeList, \edges,
//                               \edgeRecords, \groups.
//   ~randomGrid.(numFilters, numMixers, numMults, seed) -> (nodes:, edges:)
//   ~panic.value -- free everything currently running.
//
// Live control after ~makeGrid:
//   ~grid.nodes[\f1].synth.set(\freq, 200, \rq, 0.02)
//   ~grid.edgeRecords[3].synth.set(\gain, 0.8, \gainLfoDepth, 0.2)

(
~fbAllocatedBuses  = ~fbAllocatedBuses  ? [];
~fbAllocatedGroups = ~fbAllocatedGroups ? [];

~panic = {
	if (~grid.notNil or: { ~fbAllocatedGroups.notEmpty }) {
		~fbAllocatedGroups.do({ |g| g.freeAll; g.free });
		~fbAllocatedBuses.do(_.free);
		~fbAllocatedGroups = [];
		~fbAllocatedBuses = [];
		~grid = nil;
		"--- ~panic: grid torn down ---".postln;
	} {
		"--- ~panic: nothing to tear down ---".postln;
	};
};

// --- ~makeGrid ----------------------------------------------------------------
~makeGrid = { |nodes, edges|
	var nodeMap = ();
	var incoming = ();          // dstId -> [(src:, gain:, port:, opts:), ...]
	var edgeRecords = [];       // ordered list of edge metadata + \fbEdge synth
	var multInputBuses = ();    // multId -> [Bus, Bus, ...]  (one per edge)
	var grpSource, grpEdge, grpInternal, grpMaster;
	var masterL, masterR;
	var noiseBus;
	var sinkIds, internalIds;
	// Baseline+spread macro snapshot. Computed once from the spec just
	// before synths are instantiated, then handed to each filter / edge
	// so the SynthDef can interpolate around the grid's means at audio
	// rate. Separate gain means for audio-port and FM-port edges.
	var filterSpecs, freqMean, rqMean, slopeMean, foldMean, fmIndexMean;
	var audioGainMean, fmGainMean;

	~panic.value;

	sinkIds     = [\outL, \outR];
	internalIds = nodes.collect({ |n| n[\id] });

	// Validate node specs and uniqueness.
	if (internalIds.asSet.size != internalIds.size) {
		Error("Duplicate node id in nodes list").throw;
	};
	(internalIds ++ sinkIds ++ [\noise]).do({ |id|
		if (sinkIds.includes(id).not and: { id == \noise }.not and: { internalIds.includes(id).not }) {
			Error("Internal id collision: %".format(id)).throw;
		};
	});
	nodes.do({ |n|
		var t = n[\type];
		if ([\filter, \mixer, \mult].includes(t).not) {
			Error("Unknown node type: % on node %".format(t, n[\id])).throw;
		};
	});

	// Bucket edges by destination, validate src/dst exist. Each incoming
	// entry stores its `port` (\audio or \fm) so arity checks can treat
	// the two streams independently.
	edges.do({ |e|
		var src = e[0], dst = e[1], gain = e[2];
		var opts = if (e.size > 3 and: { e[3].isKindOf(Event) }) { e[3] } { () };
		var port = opts[\port] ? \audio;
		if (src == dst) { Error("Self-loop edge not allowed: %".format(e)).throw };
		if (src != \noise and: { internalIds.includes(src).not }) {
			Error("Edge source unknown: % (in edge %)".format(src, e)).throw;
		};
		if (sinkIds.includes(dst).not and: { internalIds.includes(dst).not }) {
			Error("Edge dest unknown: % (in edge %)".format(dst, e)).throw;
		};
		if ([\audio, \fm].includes(port).not) {
			Error("Unknown edge port %; expected \\audio or \\fm (edge %)".format(port, e)).throw;
		};
		if (port == \fm) {
			if (sinkIds.includes(dst)) {
				Error("FM edge target must be a filter, not sink %".format(dst)).throw;
			};
			// Defer "must be a filter" check until after we know dst's type.
		};
		incoming[dst] = (incoming[dst] ? []).add((src: src, gain: gain, port: port, opts: opts));
	});

	// Validate arity per node type. Filters allow at most 1 audio input
	// and any number of FM inputs (audio-rate linear FM modulators).
	nodes.do({ |n|
		var id = n[\id];
		var inc = incoming[id] ? [];
		var audioInc = inc.select({ |x| x[\port] == \audio });
		var fmInc    = inc.select({ |x| x[\port] == \fm });
		if (n[\type] != \filter and: { fmInc.notEmpty }) {
			Error("FM edges only allowed into filters; node % is a %".format(id, n[\type])).throw;
		};
		switch(n[\type],
			\filter, { if (audioInc.size < 1) { Error("Filter % needs at least 1 audio input, got %".format(id, audioInc.size)).throw } },
			\mixer,  { if (audioInc.size < 1 or: { audioInc.size > 16 }) { Error("Mixer % needs 1..16 inputs, got %".format(id, audioInc.size)).throw } },
			\mult,   { if (audioInc.size < 2 or: { audioInc.size > 8 }) { Error("Mult % needs 2..8 inputs, got %".format(id, audioInc.size)).throw } }
		);
	});
	sinkIds.do({ |id|
		var inc = incoming[id] ? [];
		if (inc.size < 1) {
			("WARN: sink % has no incoming edges -> silence on that channel".format(id)).postln;
		};
	});

	// Execution-order groups. grpEdge sits between source and internal so
	// every edge has a clean, uniform 1-block (InFeedback) latency from any
	// internal node to its destinations, while noise -> filter remains
	// zero-latency.
	grpSource   = Group.new(s);
	grpEdge     = Group.after(grpSource);
	grpInternal = Group.after(grpEdge);
	grpMaster   = Group.after(grpInternal);
	~fbAllocatedGroups = [grpSource, grpEdge, grpInternal, grpMaster];

	// Noise bus + node entry.
	noiseBus = Bus.audio(s, 1);
	~fbAllocatedBuses = ~fbAllocatedBuses ++ [noiseBus];
	nodeMap[\noise] = (id: \noise, type: \source, outBus: noiseBus);

	// Master sinks.
	masterL = Bus.audio(s, 1);
	masterR = Bus.audio(s, 1);
	~fbAllocatedBuses = ~fbAllocatedBuses ++ [masterL, masterR];
	nodeMap[\outL] = (id: \outL, type: \sink, sinkBus: masterL);
	nodeMap[\outR] = (id: \outR, type: \sink, sinkBus: masterR);

	// Internal node buses: every node gets an output bus, and non-mult
	// nodes get a shared input bus that all incoming edges write into
	// additively. Mults are handled per-edge below (multiplication can't be
	// pre-summed). Filters additionally get an fmInBus that audio-rate FM
	// edges write into, kept separate from the audio input bus so the
	// filter SynthDef can read it independently for linear FM.
	nodes.do({ |n|
		var outB = Bus.audio(s, 1);
		var entry = (id: n[\id], type: n[\type], spec: n, outBus: outB);
		~fbAllocatedBuses = ~fbAllocatedBuses ++ [outB];
		if (n[\type] != \mult) {
			var inB = Bus.audio(s, 1);
			~fbAllocatedBuses = ~fbAllocatedBuses ++ [inB];
			entry[\inBus] = inB;
		};
		if (n[\type] == \filter) {
			var fmB = Bus.audio(s, 1);
			~fbAllocatedBuses = ~fbAllocatedBuses ++ [fmB];
			entry[\fmInBus] = fmB;
		};
		nodeMap[n[\id]] = entry;
	});

	// Baseline+spread macro snapshot. Compute the grid's per-parameter
	// means now so we can pass them as fixed controls to each filter /
	// edge synth. Each macro slider then interpolates around its
	// respective mean at audio rate (see \fbBandpass / \fbEdge for the
	// formulae).
	filterSpecs = nodes.select({ |n| n[\type] == \filter });
	freqMean = 440; rqMean = 0.1; slopeMean = 1; foldMean = 0; fmIndexMean = 0;
	if (filterSpecs.notEmpty) {
		freqMean    = (filterSpecs
			.collect({ |n| (n[\freq]    ? 440).max(20).log }).sum / filterSpecs.size).exp;
		rqMean      = (filterSpecs
			.collect({ |n| (n[\rq]      ? 0.1).max(0.0001).log }).sum / filterSpecs.size).exp;
		slopeMean   = filterSpecs
			.collect({ |n| n[\slope]    ? 1 }).sum / filterSpecs.size;
		foldMean    = filterSpecs
			.collect({ |n| n[\fold]     ? 0 }).sum / filterSpecs.size;
		fmIndexMean = filterSpecs
			.collect({ |n| n[\fmIndex]  ? 0 }).sum / filterSpecs.size;
	};
	// Edge gain means, bucketed by port. These are baked into each edge
	// synth's \gainMean control at spawn so the baseline+spread macros
	// can interpolate without the engine having to remember them.
	block({
		var audioGains = edges.select({ |e|
			var opts = if (e.size > 3 and: { e[3].isKindOf(Event) }) { e[3] } { () };
			(opts[\port] ? \audio) == \audio
		}).collect({ |e| e[2] });
		var fmGains = edges.select({ |e|
			var opts = if (e.size > 3 and: { e[3].isKindOf(Event) }) { e[3] } { () };
			(opts[\port] ? \audio) == \fm
		}).collect({ |e| e[2] });
		audioGainMean = if (audioGains.notEmpty) { audioGains.sum / audioGains.size } { 0 };
		fmGainMean    = if (fmGains.notEmpty)    { fmGains.sum    / fmGains.size }    { 0 };
	});

	// Source: continuous pink noise.
	Synth(\fbNoise, [\outBus, noiseBus, \amp, 0.01], grpSource);

	// Per-edge \fbEdge synths. Each edge becomes one synth that owns its
	// gain (+ optional LFO). The destination bus depends on (a) whether
	// the destination is a sink, mult, or filter/mixer, and (b) for
	// filter destinations, whether the edge port is \audio or \fm.
	edges.do({ |e|
		var src = e[0], dst = e[1], gain = e[2];
		var opts = if (e.size > 3 and: { e[3].isKindOf(Event) }) { e[3] } { () };
		var port = opts[\port] ? \audio;
		var srcBus = nodeMap[src][\outBus];
		var dstNode = nodeMap[dst];
		var dstInBus, args, synth, gMean;

		if (sinkIds.includes(dst)) {
			// Sink: write additively into the master L/R bus. (FM edges
			// were already rejected for sinks during validation above.)
			dstInBus = dstNode[\sinkBus];
		} {
			if (port == \fm) {
				// FM edges must target a filter (validated above) and
				// write into its dedicated fmInBus.
				if (dstNode[\type] != \filter) {
					Error("FM edge target must be a filter, got % (%)".format(dst, dstNode[\type])).throw;
				};
				dstInBus = dstNode[\fmInBus];
			} {
				if (dstNode[\type] == \mult) {
					// Mult: every edge gets its own dedicated input bus
					// so the mult can read N independent signals.
					var b = Bus.audio(s, 1);
					~fbAllocatedBuses = ~fbAllocatedBuses ++ [b];
					dstInBus = b;
					multInputBuses[dst] = (multInputBuses[dst] ? []).add(b);
				} {
					// Filter / mixer: all audio edges write into one
					// shared audio input bus.
					dstInBus = dstNode[\inBus];
				};
			};
		};

		gMean = if (port == \fm) { fmGainMean } { audioGainMean };
		args = [
			\inBus,         srcBus,
			\outBus,        dstInBus,
			\gain,          gain,
			\gainMean,      gMean,
			\gainBaseline,  0,
			\gainSpread,    1,
			\gainLfoRate,   opts[\gainLfoRate]  ? 0.1,
			\gainLfoDepth,  opts[\gainLfoDepth] ? 0,
			\gainLfoShape,  opts[\gainLfoShape] ? 0
		];
		synth = Synth(\fbEdge, args, grpEdge);
		edgeRecords = edgeRecords.add((
			src: src, dst: dst, gain: gain, port: port,
			inBus: srcBus, outBus: dstInBus,
			lfo: opts, synth: synth
		));
	});

	// Instantiate each internal node's synth. Filters/mixers read from
	// their shared input bus; mults read the array of per-edge buses.
	nodes.do({ |n|
		var id = n[\id];
		var entry = nodeMap[id];
		var synth, args;

		switch(n[\type],
			\filter, {
				args = [
					\inBus,            entry[\inBus],
					\fmInBus,          entry[\fmInBus],
					\outBus,           entry[\outBus],
					\freq,             n[\freq]  ? 440,
					\rq,               n[\rq]    ? 0.1,
					\slope,            n[\slope] ? 1,
					\amp,              n[\amp]   ? 0.7,
					\fold,             n[\fold]  ? 0,
					\fmIndex,          n[\fmIndex] ? 0,
					// per-param baseline + spread macros default to identity
					\freqBaseline,     1, \freqSpread,    1,
					\rqBaseline,       1, \rqSpread,      1,
					\slopeBaseline,    0, \slopeSpread,   1,
					\foldBaseline,     0, \foldSpread,    1,
					\fmIndexBaseline,  0, \fmIndexSpread, 1,
					// grid-wide per-param means (snapshot at ~makeGrid time)
					\freqMean,         freqMean,
					\rqMean,           rqMean,
					\slopeMean,        slopeMean,
					\foldMean,         foldMean,
					\fmIndexMean,      fmIndexMean,
					\freqLfoRate,      n[\freqLfoRate]   ? 0.1,
					\freqLfoDepth,     n[\freqLfoDepth]  ? 0,
					\freqLfoShape,     n[\freqLfoShape]  ? 0,
					\rqLfoRate,        n[\rqLfoRate]     ? 0.1,
					\rqLfoDepth,       n[\rqLfoDepth]    ? 0,
					\rqLfoShape,       n[\rqLfoShape]    ? 0,
					\slopeLfoRate,     n[\slopeLfoRate]  ? 0.1,
					\slopeLfoDepth,    n[\slopeLfoDepth] ? 0,
					\slopeLfoShape,    n[\slopeLfoShape] ? 0,
					\foldLfoRate,      n[\foldLfoRate]   ? 0.1,
					\foldLfoDepth,     n[\foldLfoDepth]  ? 0,
					\foldLfoShape,     n[\foldLfoShape]  ? 0,
					\fmIndexLfoRate,   n[\fmIndexLfoRate]  ? 0.1,
					\fmIndexLfoDepth,  n[\fmIndexLfoDepth] ? 0,
					\fmIndexLfoShape,  n[\fmIndexLfoShape] ? 0
				];
				synth = Synth(\fbBandpass, args, grpInternal);
			},
			\mixer, {
				args = [
					\inBus,  entry[\inBus],
					\outBus, entry[\outBus],
					\amp,    n[\amp] ? 1
				];
				synth = Synth(\fbMixer, args, grpInternal);
			},
			\mult, {
				var inBuses = (multInputBuses[id] ? []).collect(_.index);
				args = [
					\outBus, entry[\outBus],
					\ins,    inBuses,
					\amp,    n[\amp] ? 1
				];
				synth = Synth(("fbMult_" ++ inBuses.size).asSymbol, args, grpInternal);
			}
		);
		entry[\synth] = synth;
	});

	// Master safety chain reads masterL/masterR, writes hardware out 0/1.
	Synth(\fbMasterOut, [\inBusL, masterL, \inBusR, masterR], grpMaster);

	~grid = (
		nodes: nodeMap, nodeList: nodes, edges: edges,
		edgeRecords: edgeRecords, groups: ~fbAllocatedGroups,
		spreadMeans: (
			freq:     freqMean,
			rq:       rqMean,
			slope:    slopeMean,
			fold:     foldMean,
			fmIndex:  fmIndexMean,
			audioGain: audioGainMean,
			fmGain:    fmGainMean
		)
	);
	"--- ~makeGrid: % internal nodes, % edges (% edge synths) ---".format(
		nodes.size, edges.size, edgeRecords.size).postln;
	if (filterSpecs.notEmpty) {
		"--- spread means: freq=% rq=% slope=% fold=% fmIndex=% ---".format(
			freqMean.round(0.1), rqMean.round(0.001),
			slopeMean.round(0.01), foldMean.round(0.01),
			fmIndexMean.round(0.1)).postln;
	};
	"--- edge gain means: audio=% fm=% ---".format(
		audioGainMean.round(0.001), fmGainMean.round(0.001)).postln;
	~grid;
};

// --- ~randomGrid --------------------------------------------------------------
// Returns (nodes:, edges:) suitable for ~makeGrid. Pure data, no synths started.
// About 35% of edges get a random gain LFO so the grid breathes / pulses
// right out of the box. The macro panel's preset buttons can re-roll them.
~randomGrid = { |numFilters = 6, numMixers = 2, numMults = 0, seed|
	var nodes = [];
	var edges = [];
	var filterIds, mixerIds, multIds, allInternalIds, srcPool;
	var pickSources, harmonicFreqs, addEdge;

	if (seed.notNil) { thisThread.randSeed = seed };

	filterIds = numFilters.collect({ |i| ("f" ++ (i + 1)).asSymbol });
	mixerIds  = numMixers.collect({  |i| ("m" ++ (i + 1)).asSymbol });
	multIds   = numMults.collect({   |i| ("x" ++ (i + 1)).asSymbol });
	allInternalIds = filterIds ++ mixerIds ++ multIds;

	// Source pool for random picks: noise plus every internal node output.
	// We weight noise slightly so it's frequently chosen (ensures the network
	// is actually excited).
	srcPool = [\noise, \noise] ++ allInternalIds;

	// Pick N distinct sources for a destination, excluding self.
	pickSources = { |dstId, n|
		var pool = srcPool.reject({ |s| s == dstId });
		var picked = [];
		var attempts = 0;
		while ({ picked.size < n and: { attempts < 200 } }) {
			var pick = pool.choose;
			if (picked.includes(pick).not) { picked = picked.add(pick) };
			attempts = attempts + 1;
		};
		picked
	};

	// Harmonic-ish frequencies, biased low: base picks a fundamental in
	// the E1..F2 range (≈ 40..85 Hz, so C2 / 65 Hz sits inside it), then
	// harmonic ratios spread filters up to ~F4 max. The geometric mean of
	// the resulting freqs lands around B2/C3, which means the freq-level
	// macro at 1× already feels "around C2 range" out of the box; pull
	// the level slider higher to transpose the whole grid up.
	harmonicFreqs = { |n|
		var base = exprand(40.0, 85.0);
		var ratios = [1, 1.25, 1.5, 2, 2.5, 3, 4];
		n.collect({ |i| base * ratios.choose * exprand(0.95, 1.05) });
	};

	// Append an edge, optionally with a random gain LFO and an optional
	// port (\audio default or \fm). ~35% chance the edge gets a LFO;
	// depths stay modest so an edge gain doesn't blow past unity too
	// often (\fbEdge also clips to [-3, 3] for safety). FM edges have
	// a slightly higher LFO probability and a wider depth range so the
	// FM index swells / lulls audibly out of the box.
	addEdge = { |from, to, gain, port = \audio|
		var opts = ();
		if (port == \fm) { opts[\port] = \fm };
		if (port == \fm) {
			if (0.5.coin) {
				opts[\gainLfoRate]  = exprand(0.05, 0.8);
				opts[\gainLfoDepth] = rrand(0.1, 0.4);
				opts[\gainLfoShape] = 6.rand;
			};
		} {
			if (0.35.coin) {
				opts[\gainLfoRate]  = exprand(0.02, 0.6);
				opts[\gainLfoDepth] = rrand(0.05, 0.3);
				opts[\gainLfoShape] = 6.rand;
			};
		};
		if (opts.isEmpty) {
			edges = edges.add([from, to, gain]);
		} {
			edges = edges.add([from, to, gain, opts]);
		};
	};

	// Filter nodes with randomized parameters and occasional LFO modulation.
	block({ |break|
		var freqs = harmonicFreqs.value(numFilters);
		filterIds.do({ |fid, i|
			var node = (
				id: fid, type: \filter,
				freq:  freqs[i],
				rq:    exprand(0.02, 0.12),
				slope: [1, 1, 2, 2, 3].choose,
				amp:   rrand(0.55, 0.85)
			);
		// Shape pool: 0=sin, 1=tri, 2=saw, 3=pulse, 4=LFNoise1, 5=LFNoise0.
		// Slight bias toward smoother shapes; pulses/glitches are sprinkled
		// in for character.
		if (0.5.coin) {
			node[\freqLfoRate]  = exprand(0.02, 0.4);
			node[\freqLfoDepth] = rrand(0.05, 0.4);
			node[\freqLfoShape] = 6.rand;
		};
		if (0.4.coin) {
			node[\rqLfoRate]  = exprand(0.05, 0.6);
			node[\rqLfoDepth] = rrand(0.005, 0.05);
			node[\rqLfoShape] = 6.rand;
		};
		if (0.25.coin) {
			node[\slopeLfoRate]  = exprand(0.03, 0.3);
			node[\slopeLfoDepth] = rrand(0.5, 1.5);
			node[\slopeLfoShape] = 6.rand;
		};
		// Wavefolder: ~60% of filters get a touch of fold for character.
		if (0.6.coin) {
			node[\fold] = rrand(0.4, 2.5);
		};
		if (0.3.coin) {
			node[\foldLfoRate]  = exprand(0.03, 0.5);
			node[\foldLfoDepth] = rrand(0.3, 1.5);
			node[\foldLfoShape] = 6.rand;
		};
		// Linear FM: every filter gets a non-trivial fmIndex (Hz). The
		// FM bus sums every \port:\fm edge into this filter; the index
		// scales that bus into a per-sample Hz deviation added to the
		// carrier frequency. Range 60..400 Hz keeps the FM audible
		// without immediately clipping into the 20 Hz / 18 kHz limits
		// at typical carrier frequencies (~80..1000 Hz).
		node[\fmIndex] = exprand(60.0, 400.0);
		if (0.4.coin) {
			node[\fmIndexLfoRate]  = exprand(0.02, 0.4);
			node[\fmIndexLfoDepth] = rrand(30.0, 150.0);
			node[\fmIndexLfoShape] = 6.rand;
		};
			nodes = nodes.add(node);
		});
	});

	mixerIds.do({ |mid|
		nodes = nodes.add((id: mid, type: \mixer, amp: rrand(0.6, 1.0)));
	});
	multIds.do({ |xid|
		nodes = nodes.add((id: xid, type: \mult, amp: rrand(0.8, 1.5)));
	});

	// Edges. Each filter has exactly 1 input; mixers and multipliers 2..4.
	// Guarantee at least one filter is directly excited by noise; otherwise
	// random selection can leave every filter cold and the grid is silent.
	if (filterIds.notEmpty) {
		addEdge.(\noise, filterIds[0], rrand(0.5, 0.9));
	};
	filterIds[1..].do({ |fid|
		var src = pickSources.value(fid, 1)[0];
		addEdge.(src, fid, rrand(0.4, 0.9));
	});
	mixerIds.do({ |mid|
		var n = [2, 3, 3, 4].choose;
		var picked = pickSources.value(mid, n);
		// Ensure at least one source is a filter. A mixer fed only by noise +
		// other mixers tends to produce uninteresting / silent output once
		// the empty mixers cascade.
		if (picked.any({ |s| filterIds.includes(s) }).not and: { filterIds.notEmpty }) {
			var pool = filterIds.reject({ |f| picked.includes(f) });
			if (pool.notEmpty) {
				picked[picked.size - 1] = pool.choose;
			};
		};
		picked.do({ |s|
			addEdge.(s, mid, rrand(0.3, 0.8));
		});
	});
	multIds.do({ |xid|
		var n = [2, 2, 3].choose;
		pickSources.value(xid, n).do({ |s|
			// Mults ignore gain inside their synth, but we still pass 1.0 so
			// the per-edge \fbEdge stage smoothly fades in.
			addEdge.(s, xid, 1.0);
		});
	});

	// Linear FM topology. Every filter receives 1..2 audio-rate FM edges
	// from a random pool (other filters, mixers, and noise). Each FM edge
	// is its own \fbEdge synth with its own (optionally LFO'd) gain. The
	// per-edge gain modulates how much that source contributes to the
	// filter's pre-scaled FM bus; the filter's `fmIndex` then converts
	// the summed FM bus into Hz deviation added to the carrier frequency.
	// Sources are picked from filters (other than self), mixers, and
	// noise -- noise is wideband and produces noisy carrier jitter, while
	// other filters create cross-modulation networks.
	block({
		var fmSrcPool = (filterIds ++ mixerIds ++ [\noise]);
		filterIds.do({ |fid|
			var pool = fmSrcPool.reject({ |s| s == fid });
			var fmCount = [1, 1, 1, 2].choose;
			var picked = [];
			var attempts = 0;
			while ({ picked.size < fmCount and: { attempts < 100 } }) {
				var p = pool.choose;
				if (picked.includes(p).not) { picked = picked.add(p) };
				attempts = attempts + 1;
			};
			picked.do({ |src|
				addEdge.(src, fid, rrand(0.3, 0.8), \fm);
			});
		});
	});

	// Stereo taps: 1..3 distinct sources per channel from filters + mixers.
	// Multipliers are excluded from sinks because their product can collapse
	// to silence whenever any input is silent.
	//
	// Three invariants are enforced on the stereo sinks (see also the
	// reachability fixup below):
	//   I1. Each sink has >= 1 source that is a filter. Filters are the most
	//       reliably audible nodes since at least f1 is excited directly by
	//       noise; a sink fed only by mixers can be silent if those mixers
	//       happen to be in dead branches.
	//   I2. After picking, both sinks are reachable from \noise. If a sink
	//       isn't, a direct \f1 -> sink edge is added.
	//   I3. outL and outR don't share the exact same single-source set, so
	//       the final output is actually stereo rather than dual-mono.
	block({
		var pool       = (filterIds ++ mixerIds);
		var sinkPicks  = ( \outL: [], \outR: [] );

		[\outL, \outR].do({ |out|
			var n = [1, 2, 2, 3].choose;
			var picked = [];
			var attempts = 0;
			while ({ picked.size < n and: { attempts < 100 } }) {
				var p = pool.choose;
				if (picked.includes(p).not) { picked = picked.add(p) };
				attempts = attempts + 1;
			};
			// I1: ensure at least one filter source.
			if (picked.any({ |s| filterIds.includes(s) }).not
				and: { filterIds.notEmpty }) {
				var altPool = filterIds.reject({ |f| picked.includes(f) });
				if (altPool.notEmpty) {
					picked[picked.size - 1] = altPool.choose;
				};
			};
			sinkPicks[out] = picked;
		});

		// I3: anti-dual-mono. If outR's picks are entirely contained in
		// outL's picks, swap outR's last entry for something outL doesn't
		// have (preferring filters when available).
		if (sinkPicks[\outR].notEmpty
			and: { sinkPicks[\outR].every({ |s| sinkPicks[\outL].includes(s) }) }) {
			var uniqueFilters = filterIds.reject({ |f| sinkPicks[\outL].includes(f) });
			var uniqueAny     = pool.reject({ |s| sinkPicks[\outL].includes(s) });
			var swapIn = if (uniqueFilters.notEmpty) { uniqueFilters.choose }
			             { if (uniqueAny.notEmpty) { uniqueAny.choose } { nil } };
			if (swapIn.notNil) {
				sinkPicks[\outR][sinkPicks[\outR].size - 1] = swapIn;
			};
		};

		[\outL, \outR].do({ |out|
			sinkPicks[out].do({ |s|
				addEdge.(s, out, rrand(0.25, 0.55));
			});
		});
	});

	// I2: reachability fixup. Every internal node should be reachable from
	// \noise via the edge set; otherwise it sits in a dead branch. Critically
	// both \outL and \outR must be reachable so each channel has actual
	// audio. If a sink isn't reachable, add a direct edge from \f1 (always
	// reachable -- noise->f1 was forced above). The fixup edge is plain
	// (no LFO) so it's predictably audible.
	block({
		var reachable = ~reachableFrom.(edges, \noise);
		[\outL, \outR].do({ |out|
			if (reachable.includes(out).not and: { filterIds.notEmpty }) {
				edges = edges.add([filterIds[0], out, rrand(0.3, 0.5)]);
				reachable = ~reachableFrom.(edges, \noise);
				("  fixup: % had no reachable source -> added "
					"f1 -> % (gain ~0.4)".format(out, out)).postln;
			};
		});
	});

	// Final sink-connection summary (printed at boot so silent channels are
	// obvious without running an analyzer).
	[\outL, \outR].do({ |out|
		var srcs = edges.select({ |e| e[1] == out }).collect({ |e| e[0] });
		if (srcs.isEmpty) {
			("WARN: % has 0 incoming edges -> SILENT CHANNEL".format(out)).postln;
		} {
			("  sink %  <-  %  (% edges)".format(out, srcs, srcs.size)).postln;
		};
	});

	(nodes: nodes, edges: edges)
};

// --- ~ringGrid -----------------------------------------------------------
// Cyclic ring topology: f1 -> f2 -> f3 -> ... -> fN -> f1. Each filter
// feeds exactly one downstream neighbour (the next in the cycle), and
// the loop closes from fN back to f1. The result is one big feedback
// loop with the wavefolder + tanh saturation of every filter in series.
//
// Args:
//   numFilters    - 2..N filters in the ring (default 6).
//   includeNoise  - if true (default), adds \noise -> f1 with a gentle
//                   gain. Needed for guaranteed startup: a pure linear
//                   ring of BPFs has loop gain << 1 (≈ feedbackGain^N
//                   per pass, e.g. 0.6^6 ≈ 0.047), so any startup
//                   transient decays to silence in milliseconds. With
//                   noise excitation the ring is continuously kicked
//                   and the resonant filters can ring out into something
//                   musical. If you want pure self-oscillation, set this
//                   to false and crank `fold` (or the wavefolder
//                   baseline macro) high enough that loop gain > 1.
//   includeFm     - if true, also lays down random FM edges (each
//                   filter gets 1 FM source from another filter or
//                   noise). Default false so the ring starts as a
//                   clean cycle and you can opt into FM later.
//   seed          - optional integer for reproducible per-filter
//                   parameter draws and LFO assignments.
//
// Layout:
//   - Filters f1..fN with the same musical defaults as ~randomGrid
//     (C2-ish base freq, varied rq/slope, ~60% have a touch of fold,
//     ~50% have a freq LFO, etc).
//   - Ring edges: f[i] -> f[i+1 mod N] with gain ~0.6..0.75 and ~40%
//     chance of a gain LFO so the ring "breathes" between excited and
//     attenuated states.
//   - Optional noise edge: \noise -> f1, gain ~0.2..0.4.
//   - Stereo: f1 -> outL, f[floor(N/2)] -> outR. Tapping the ring at
//     two different phase positions makes the channels actually
//     stereo without needing mixers.
~ringGrid = { |numFilters = 6, includeNoise = true, includeFm = false, seed|
	var nodes = [], edges = [];
	var filterIds, freqs, addEdge;

	if (seed.notNil) { thisThread.randSeed = seed };
	if (numFilters < 2) {
		Error("~ringGrid needs numFilters >= 2 to make a cycle, got %".format(numFilters)).throw;
	};

	filterIds = numFilters.collect({ |i| ("f" ++ (i + 1)).asSymbol });

	// Same harmonic-ish low-frequency draw as ~randomGrid so the ring
	// sits in the same musical register as the random grid.
	freqs = block({
		var base = exprand(40.0, 85.0);
		var ratios = [1, 1.25, 1.5, 2, 2.5, 3, 4];
		numFilters.collect({ base * ratios.choose * exprand(0.95, 1.05) });
	});

	// Same addEdge helper as ~randomGrid: optional gain LFO with port-
	// dependent probability and depth. Audio edges 35% LFO; FM edges
	// 50% LFO with wider depth.
	addEdge = { |from, to, gain, port = \audio|
		var opts = ();
		if (port == \fm) { opts[\port] = \fm };
		if (port == \fm) {
			if (0.5.coin) {
				opts[\gainLfoRate]  = exprand(0.05, 0.8);
				opts[\gainLfoDepth] = rrand(0.1, 0.4);
				opts[\gainLfoShape] = 6.rand;
			};
		} {
			if (0.35.coin) {
				opts[\gainLfoRate]  = exprand(0.02, 0.6);
				opts[\gainLfoDepth] = rrand(0.05, 0.3);
				opts[\gainLfoShape] = 6.rand;
			};
		};
		if (opts.isEmpty) {
			edges = edges.add([from, to, gain]);
		} {
			edges = edges.add([from, to, gain, opts]);
		};
	};

	// Filter nodes: same per-param randomization as ~randomGrid.
	filterIds.do({ |fid, i|
		var node = (
			id: fid, type: \filter,
			freq:  freqs[i],
			rq:    exprand(0.02, 0.12),
			slope: [1, 1, 2, 2, 3].choose,
			amp:   rrand(0.55, 0.85)
		);
		if (0.5.coin) {
			node[\freqLfoRate]  = exprand(0.02, 0.4);
			node[\freqLfoDepth] = rrand(0.05, 0.4);
			node[\freqLfoShape] = 6.rand;
		};
		if (0.4.coin) {
			node[\rqLfoRate]  = exprand(0.05, 0.6);
			node[\rqLfoDepth] = rrand(0.005, 0.05);
			node[\rqLfoShape] = 6.rand;
		};
		if (0.25.coin) {
			node[\slopeLfoRate]  = exprand(0.03, 0.3);
			node[\slopeLfoDepth] = rrand(0.5, 1.5);
			node[\slopeLfoShape] = 6.rand;
		};
		if (0.6.coin) {
			node[\fold] = rrand(0.4, 2.5);
		};
		if (0.3.coin) {
			node[\foldLfoRate]  = exprand(0.03, 0.5);
			node[\foldLfoDepth] = rrand(0.3, 1.5);
			node[\foldLfoShape] = 6.rand;
		};
		node[\fmIndex] = exprand(60.0, 400.0);
		if (0.4.coin) {
			node[\fmIndexLfoRate]  = exprand(0.02, 0.4);
			node[\fmIndexLfoDepth] = rrand(30.0, 150.0);
			node[\fmIndexLfoShape] = 6.rand;
		};
		nodes = nodes.add(node);
	});

	// Cyclic ring: each filter feeds the next, last wraps back to first.
	filterIds.do({ |fid, i|
		var nextId = filterIds[(i + 1) % filterIds.size];
		addEdge.(fid, nextId, rrand(0.55, 0.75));
	});

	// Optional noise excitation. Without this and with no wavefolder
	// drive, the ring is silent at boot (loop gain << 1 per pass).
	if (includeNoise) {
		addEdge.(\noise, filterIds[0], rrand(0.2, 0.4));
	};

	// Optional FM topology: every filter gets one FM source from a
	// random other filter, plus noise occasionally for jitter.
	if (includeFm) {
		var fmPool = filterIds ++ [\noise];
		filterIds.do({ |fid|
			var pool = fmPool.reject({ |s| s == fid });
			addEdge.(pool.choose, fid, rrand(0.3, 0.5), \fm);
		});
	};

	// Stereo: interleave odd / even positions in the ring so each
	// channel sums the loop at multiple phases. Single-tap stereo on a
	// noise-fed ring sounds unbalanced (the filter nearest the noise
	// injection is quiet, filters further around the cycle are much
	// hotter because they see the signal after several amplification
	// stages); interleaved tapping gives both channels a similar mix
	// of "young" and "matured" energy.
	block({
		var leftIds  = filterIds.select({ |id, i| i.even });
		var rightIds = filterIds.select({ |id, i| i.odd  });
		// Edge case: numFilters == 1 means odd-position list is empty;
		// fall back to tapping the only filter on both sides.
		if (rightIds.isEmpty) { rightIds = leftIds };
		leftIds .do({ |id| addEdge.(id, \outL, rrand(0.25, 0.4)) });
		rightIds.do({ |id| addEdge.(id, \outR, rrand(0.25, 0.4)) });
	});

	// Final sink-connection summary (mirrors ~randomGrid output).
	[\outL, \outR].do({ |out|
		var srcs = edges.select({ |e| e[1] == out }).collect({ |e| e[0] });
		("  sink %  <-  %  (% edges)".format(out, srcs, srcs.size)).postln;
	});

	(nodes: nodes, edges: edges)
};

// BFS-style reachability over the edge list (cycles are handled by the
// fixed-point loop). Returns a Set of node ids reachable from startId,
// including startId itself.
~reachableFrom = { |edges, startId|
	var reachable = Set[startId];
	var changed = true;
	while ({ changed }) {
		changed = false;
		edges.do({ |e|
			var src = e[0], dst = e[1];
			if (reachable.includes(src) and: { reachable.includes(dst).not }) {
				reachable.add(dst);
				changed = true;
			};
		});
	};
	reachable
};

// Pretty-print a (nodes, edges) spec.
~printGrid = { |spec|
	"--- Grid (% nodes, % edges) ---".format(spec[\nodes].size, spec[\edges].size).postln;
	spec[\nodes].do({ |n|
		var extra = switch(n[\type],
			\filter, { "freq=% rq=% slope=% fold=% fmIndex=%".format(
				n[\freq].round(0.1),
				n[\rq].round(0.001),
				n[\slope],
				(n[\fold] ? 0).round(0.01),
				(n[\fmIndex] ? 0).round(0.1)
			) },
			\mixer,  { "amp=%".format((n[\amp] ? 1).round(0.01)) },
			\mult,   { "amp=%".format((n[\amp] ? 1).round(0.01)) }
		);
		"  %  %  %".format(n[\id], n[\type], extra).postln;
	});
	spec[\edges].do({ |e|
		var src = e[0], dst = e[1], gain = e[2];
		var opts = if (e.size > 3 and: { e[3].isKindOf(Event) }) { e[3] } { () };
		var port = opts[\port] ? \audio;
		var arrow = if (port == \fm) { "~~fm~>" } { "->" };
		var lfoStr = "";
		if (opts[\gainLfoRate].notNil or: { opts[\gainLfoDepth].notNil }) {
			lfoStr = "  lfo(rate=% Hz, depth=%, shape=%)".format(
				(opts[\gainLfoRate]  ? 0).round(0.001),
				(opts[\gainLfoDepth] ? 0).round(0.01),
				(opts[\gainLfoShape] ? 0)
			);
		};
		"  edge  % % %  (gain=%)%".format(src, arrow, dst, gain.round(0.01), lfoStr).postln;
	});
};

// --- Macro helpers (used by the UI macro panel) -----------------------------
// Each operates on every LFO-bearing synth in the running grid (filters +
// edges) and is safe to call when the grid is empty (no-ops).

~filterSynths = {
	if (~grid.isNil) { [] } {
		~grid[\nodeList]
			.select({ |n| n[\type] == \filter })
			.collect({ |n| ~grid[\nodes][n[\id]][\synth] })
			.reject(_.isNil)
	};
};

~edgeSynths = {
	if (~grid.isNil) { [] } {
		~grid[\edgeRecords]
			.collect({ |er| er[\synth] })
			.reject(_.isNil)
	};
};

// Only the FM-port edge synths (subset of ~edgeSynths).
~fmEdgeSynths = {
	if (~grid.isNil) { [] } {
		~grid[\edgeRecords]
			.select({ |er| er[\port] == \fm })
			.collect({ |er| er[\synth] })
			.reject(_.isNil)
	};
};

// Only the audio-port edge synths (subset of ~edgeSynths). Audio and FM
// edges have separate baseline+spread macros so they can be sculpted
// independently.
~audioEdgeSynths = {
	if (~grid.isNil) { [] } {
		~grid[\edgeRecords]
			.select({ |er| er[\port] == \audio })
			.collect({ |er| er[\synth] })
			.reject(_.isNil)
	};
};

// Set a single control to the same value on every LFO-bearing synth
// (filters AND edges). The macro slider `\lfoRateScale` / `\lfoDepthScale`
// keys are shared between the two SynthDefs, so one call covers both.
~setAllLfo = { |key, val|
	~filterSynths.value.do({ |syn| syn.set(key, val) });
	~edgeSynths.value  .do({ |syn| syn.set(key, val) });
};

// Broadcast a control to every filter synth only (e.g. \freqBaseline,
// \fmIndexScale, etc -- controls that don't exist on \fbEdge).
~setAllFilters = { |key, val|
	~filterSynths.value.do({ |syn| syn.set(key, val) });
};

// Broadcast a control to every FM-port edge synth only.
~setAllFmEdges = { |key, val|
	~fmEdgeSynths.value.do({ |syn| syn.set(key, val) });
};

// Broadcast a control to every audio-port edge synth only.
~setAllAudioEdges = { |key, val|
	~audioEdgeSynths.value.do({ |syn| syn.set(key, val) });
};

// Re-roll the base FM modulation index on every filter, sampled exp in
// [minHz, maxHz]. Per-filter fmIndex LFO settings keep their own values;
// only the carrier amount changes.
~rerollFmIndex = { |minHz = 60, maxHz = 400|
	~filterSynths.value.do({ |syn|
		syn.set(\fmIndex, exprand(minHz, maxHz));
	});
};

// Convenience: collapse / expand ALL per-param spreads in one call.
// spread = 0 -> every filter collapses to its (mean + baseline) and
// every edge collapses to its (gainMean + gainBaseline);
// spread = 1 -> identity (no-op).
~setSpread = { |spread = 1|
	~setAllFilters.(\freqSpread,    spread);
	~setAllFilters.(\rqSpread,      spread);
	~setAllFilters.(\slopeSpread,   spread);
	~setAllFilters.(\foldSpread,    spread);
	~setAllFilters.(\fmIndexSpread, spread);
	~setAllAudioEdges.(\gainSpread, spread);
	~setAllFmEdges.(\gainSpread,    spread);
};

// Convenience: reset every per-param baseline back to its identity
// value (1 for log params, 0 for linear / additive params).
~setAllBaselinesIdentity = {
	~setAllFilters.(\freqBaseline,    1);
	~setAllFilters.(\rqBaseline,      1);
	~setAllFilters.(\slopeBaseline,   0);
	~setAllFilters.(\foldBaseline,    0);
	~setAllFilters.(\fmIndexBaseline, 0);
	~setAllAudioEdges.(\gainBaseline, 0);
	~setAllFmEdges.(\gainBaseline,    0);
};

// Backwards-compat: ~setFreqLevel writes the freq baseline (multiplicative)
// on every filter. 1 = no shift, 0.5 = down 1 octave, 2 = up 1 octave.
~setFreqLevel = { |level = 1|
	~setAllFilters.(\freqBaseline, level);
};

// Re-roll the *shape* index for every LFO on every filter (4 each) and
// every edge (1 each), picking from `shapePool` (an array of integers 0..5).
// Each LFO picks independently so the grid ends up with varied colours.
~rerollLfoShapes = { |shapePool|
	~filterSynths.value.do({ |syn|
		syn.set(
			\freqLfoShape,    shapePool.choose,
			\rqLfoShape,      shapePool.choose,
			\slopeLfoShape,   shapePool.choose,
			\foldLfoShape,    shapePool.choose,
			\fmIndexLfoShape, shapePool.choose
		);
	});
	~edgeSynths.value.do({ |syn|
		syn.set(\gainLfoShape, shapePool.choose);
	});
};

// Re-roll the *rate* for every LFO on every filter and every edge,
// sampled exp in [minHz, maxHz].
~rerollLfoRates = { |minHz, maxHz|
	~filterSynths.value.do({ |syn|
		syn.set(
			\freqLfoRate,    exprand(minHz, maxHz),
			\rqLfoRate,      exprand(minHz, maxHz),
			\slopeLfoRate,   exprand(minHz, maxHz),
			\foldLfoRate,    exprand(minHz, maxHz),
			\fmIndexLfoRate, exprand(minHz, maxHz)
		);
	});
	~edgeSynths.value.do({ |syn|
		syn.set(\gainLfoRate, exprand(minHz, maxHz));
	});
};

// Randomize per-LFO depths within musical ranges. fmIndexLfoDepth is in Hz
// (it modulates the per-filter FM index directly), so its range is much
// larger than the others.
~rerollLfoDepths = {
	~filterSynths.value.do({ |syn|
		syn.set(
			\freqLfoDepth,    rrand(0.05, 0.5),
			\rqLfoDepth,      rrand(0.005, 0.06),
			\slopeLfoDepth,   rrand(0.2, 1.5),
			\foldLfoDepth,    rrand(0.2, 1.5),
			\fmIndexLfoDepth, rrand(20.0, 150.0)
		);
	});
	~edgeSynths.value.do({ |syn|
		syn.set(\gainLfoDepth, rrand(0.05, 0.3));
	});
};

// Silence all LFO modulation (depths -> 0) on filters AND edges. Useful
// while tweaking base parameters by ear.
~zeroLfoDepths = {
	~filterSynths.value.do({ |syn|
		syn.set(
			\freqLfoDepth,    0,
			\rqLfoDepth,      0,
			\slopeLfoDepth,   0,
			\foldLfoDepth,    0,
			\fmIndexLfoDepth, 0
		);
	});
	~edgeSynths.value.do({ |syn|
		syn.set(\gainLfoDepth, 0);
	});
};

"--- 10-engine.scd: ~makeGrid, ~randomGrid, ~printGrid, ~panic ready ---".postln;
"--- 10-engine.scd: macro helpers ready: ~setAllLfo / ~setAllFilters / ~setAllAudioEdges / ~setAllFmEdges / ~rerollLfo* / ~rerollFmIndex / ~setSpread / ~setFreqLevel / ~setAllBaselinesIdentity / ~zeroLfoDepths ---".postln;
)
