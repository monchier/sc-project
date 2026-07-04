// SynthDefs for the feedback grid.
//
// Node types in the graph:
//   - filter      : 1 input, 1 output (resonant bandpass cascade with LFO mod).
//   - mixer       : 1 input bus (pre-summed by upstream edges), 1 output.
//   - mult(N)     : N input buses, 1 output. Output = product, soft-clipped.
//   - noise       : source, output only.
//   - outL/outR   : sinks, receive contributions via additive \fbEdge writes.
//
// Edges are FIRST-CLASS synths (\fbEdge). Each edge carries its own gain
// stage, with an optional independent LFO on the gain (rate/depth/shape).
// All LFO-bearing synths (filters AND edges) accept the global
// lfoRateScale / lfoDepthScale macros so the macro panel can move every
// LFO in the grid at once.
//
// Every internal read uses InFeedback.ar so any topology (including cycles
// through any node type) is legal at a 1-block (~1.3 ms @ 48 kHz) delay.
//
// Execution order at runtime (groups in order):
//   grpSource   -> \fbNoise
//   grpEdge     -> all \fbEdge synths read sources, additively write into
//                  pre-summed node-input buses (or per-edge buses for mults).
//   grpInternal -> \fbBandpass, \fbMixer, \fbMult_N read their input bus(es),
//                  process, write to their output bus.
//   grpMaster   -> \fbMasterOut reads masterL/masterR, applies safety chain,
//                  writes hardware out 0/1.
//
// Safety chain (defense in depth):
//   - tanh() inside every filter and multiplier -> bounds in-loop signal.
//   - LeakDC after every saturator -> stops DC drift from feedback.
//   - \fbEdge clips post-LFO gain to [-3, 3] so a runaway slider can't
//     send absurd amounts of feedback.
//   - Master: LeakDC -> tanh -> Limiter -> clip2.

(
SynthDef(\fbNoise, { |outBus = 0, amp = 0.05|
	Out.ar(outBus, PinkNoise.ar(amp));
}).add;

// Edge: an active wire between two buses. Reads via InFeedback so cycles
// work. The gain has its own per-edge LFO and respects the global
// lfoRateScale / lfoDepthScale macros for unified control alongside the
// filter LFOs.
//
// Modulated gain is ADDITIVE around `gain` (gain + lfo * depth * depthMul),
// clipped to [-3, 3]. Negative gain is allowed and equivalent to phase
// inversion, which can cause interesting partial cancellations at mixer /
// sink inputs that have multiple sources.
SynthDef(\fbEdge, { |
	inBus = 0, outBus = 0, gain = 0,
	// Gain baseline + spread macros. The engine snapshots a per-port
	// mean (separate means for audio edges and FM edges) at ~makeGrid
	// time and broadcasts it here. Math is linear because edge gains
	// are signed [-3, 3].
	//   gainEff = (gainMean + gainBaseline) + (gain - gainMean) * gainSpread
	gainBaseline = 0, gainSpread = 1, gainMean = 0,
	gainLfoRate = 0.1, gainLfoDepth = 0, gainLfoShape = 0,
	lfoRateScale = 1, lfoDepthScale = 1
	|
	var rateMul  = Lag.kr(lfoRateScale.clip(0.01, 50), 0.05);
	var depthMul = Lag.kr(lfoDepthScale.clip(0, 4), 0.05);
	var baseEff   = Lag.kr(gainBaseline.clip(-3, 3), 0.05);
	var spreadEff = Lag.kr(gainSpread.clip(0, 4), 0.08);
	// Compose baseline + spread before the LFO is added so the macros
	// affect the *base* gain only -- the LFO modulation depth is still
	// in absolute edge-gain units.
	var gainEff   = ((gainMean + baseEff) + ((gain - gainMean) * spreadEff)).clip(-3, 3);
	var rateEff   = gainLfoRate * rateMul;
	var lfo = SelectX.kr(gainLfoShape.clip(0, 5.999), [
		SinOsc.kr(rateEff),       LFTri.kr(rateEff),
		LFSaw.kr(rateEff),        LFPulse.kr(rateEff, 0, 0.5).range(-1, 1),
		LFNoise1.kr(rateEff),     LFNoise0.kr(rateEff)
	]);
	var g    = (gainEff + (lfo * gainLfoDepth * depthMul)).clip(-3, 3);
	var gLag = Lag.kr(g, 0.05);
	Out.ar(outBus, InFeedback.ar(inBus, 1) * gLag);
}).add;

// Filter: 1 audio input, 1 FM input, 1 output.
//   inBus                  - audio input bus pre-summed by upstream edges.
//   fmInBus                - FM input bus pre-summed by upstream edges with
//                            `port: \fm`. Read at audio rate and added to
//                            the carrier frequency *linearly* (Hz).
//   freq, rq, slope, amp   - base parameters.
//   fmIndex                - scalar (Hz) that scales the FM bus signal
//                            before it's added to the carrier. Total
//                            per-sample linear FM contribution =
//                            fmInput * fmIndex, in Hz.
//   *LfoRate/Depth/Shape   - independent LFO per parameter (freq is
//                            exponential / octave-based; fmIndex is linear
//                            in Hz; the rest are in their own units).
//                             shapes: 0=sin, 1=tri, 2=saw, 3=pulse,
//                                     4=smooth noise, 5=stepped noise (S&H).
//   lfoRateScale, lfoDepthScale - per-filter macros, intended to be driven
//                            from a global UI panel via ~setAllLfo.
// "slope" interpolates a 1..4 BPF cascade depth. Higher slope -> steeper
// skirts and narrower band; per-stage 1/sqrt(rq) compensates for cascade
// gain loss.
SynthDef(\fbBandpass, { |
	inBus = 0,
	fmInBus = 0,
	outBus = 0,
	freq = 440, rq = 0.1, slope = 1, amp = 0.7,
	// fmIndexScale defaults to 0 -> FM is OFF at boot regardless of the
	// per-filter fmIndex setting. The macro panel slider / preset buttons
	// (or ~setAllFilters.(\fmIndexScale, ...)) turn it on.
	fold = 0, fmIndex = 0, fmIndexScale = 0,
	// Per-parameter baseline + spread macros. The engine snapshots the
	// grid's per-parameter means at ~makeGrid time and broadcasts them
	// here so each filter can compute its effective value in-place.
	//
	//   baseline   -> shifts the mean.
	//                  log params (freq, rq):  multiplicative (default 1).
	//                  linear params (slope, fold, fmIndex): additive (default 0).
	//   spread     -> scales each filter's deviation from the mean.
	//                  spread = 0 -> all filters collapse to (mean+baseline).
	//                  spread = 1 -> original per-filter values (no-op).
	//                  spread > 1 -> deviation amplified, filters diverge.
	//
	// Formulae (all clipped to safe ranges before use):
	//   freqEff   = freqMean * freqBaseline * (freq/freqMean)^freqSpread
	//   rqEff     = rqMean   * rqBaseline   * (rq/rqMean)^rqSpread
	//   slopeEff  = (slopeMean + slopeBaseline) + (slope - slopeMean) * slopeSpread
	//   foldEff   = (foldMean  + foldBaseline ) + (fold  - foldMean ) * foldSpread
	//   fmIndexEff= (fmIndexMean + fmIndexBaseline) + (fmIndex - fmIndexMean) * fmIndexSpread
	freqBaseline    = 1, freqSpread    = 1,
	rqBaseline      = 1, rqSpread      = 1,
	slopeBaseline   = 0, slopeSpread   = 1,
	foldBaseline    = 0, foldSpread    = 1,
	fmIndexBaseline = 0, fmIndexSpread = 1,
	freqMean = 440, rqMean = 0.1, slopeMean = 1, foldMean = 0, fmIndexMean = 0,
	freqLfoRate = 0.1, freqLfoDepth = 0, freqLfoShape = 0,
	rqLfoRate   = 0.1, rqLfoDepth   = 0, rqLfoShape   = 0,
	slopeLfoRate = 0.1, slopeLfoDepth = 0, slopeLfoShape = 0,
	foldLfoRate  = 0.1, foldLfoDepth  = 0, foldLfoShape  = 0,
	fmIndexLfoRate = 0.1, fmIndexLfoDepth = 0, fmIndexLfoShape = 0,
	lfoRateScale = 1, lfoDepthScale = 1
	|
	var rateMul  = Lag.kr(lfoRateScale.clip(0.01, 50), 0.05);
	var depthMul = Lag.kr(lfoDepthScale.clip(0, 4), 0.05);

	// Smoothed baseline/spread values so the macro sliders don't zipper.
	var freqBaseEff    = Lag.kr(freqBaseline.clip(0.0625, 16), 0.05);
	var freqSpreadEff  = Lag.kr(freqSpread.clip(0, 4), 0.08);
	var rqBaseEff      = Lag.kr(rqBaseline.clip(0.05, 10), 0.05);
	var rqSpreadEff    = Lag.kr(rqSpread.clip(0, 4), 0.08);
	var slopeBaseEff   = Lag.kr(slopeBaseline.clip(-3, 3), 0.08);
	var slopeSpreadEff = Lag.kr(slopeSpread.clip(0, 4), 0.08);
	var foldBaseEff    = Lag.kr(foldBaseline.clip(-5, 5), 0.08);
	var foldSpreadEff  = Lag.kr(foldSpread.clip(0, 4), 0.08);
	var fmIdxBaseEff   = Lag.kr(fmIndexBaseline.clip(-2000, 2000), 0.05);
	var fmIdxSpreadEff = Lag.kr(fmIndexSpread.clip(0, 4), 0.08);

	// Effective per-param values after baseline + spread are applied.
	// Wrapped in .max(...) to keep the log defined and clipped to the
	// same ranges the per-filter sliders honour.
	var freqEff  = (freqMean * freqBaseEff
		* ((freq.max(20) / freqMean.max(20)) ** freqSpreadEff)).clip(20, 18000);
	var rqEff    = (rqMean * rqBaseEff
		* ((rq.max(0.0001) / rqMean.max(0.0001)) ** rqSpreadEff)).clip(0.003, 2);
	var slopeEff = ((slopeMean + slopeBaseEff)
		+ ((slope - slopeMean) * slopeSpreadEff)).clip(1, 4);
	var foldEff  = ((foldMean  + foldBaseEff)
		+ ((fold  - foldMean ) * foldSpreadEff)).clip(0, 5);
	var fmIndexEffBase = ((fmIndexMean + fmIdxBaseEff)
		+ ((fmIndex - fmIndexMean) * fmIdxSpreadEff)).max(0);

	var freqRateEff    = freqLfoRate    * rateMul;
	var rqRateEff      = rqLfoRate      * rateMul;
	var slopeRateEff   = slopeLfoRate   * rateMul;
	var foldRateEff    = foldLfoRate    * rateMul;
	var fmIndexRateEff = fmIndexLfoRate * rateMul;

	var freqLfo  = SelectX.kr(freqLfoShape.clip(0, 5.999),  [
		SinOsc.kr(freqRateEff),   LFTri.kr(freqRateEff),
		LFSaw.kr(freqRateEff),    LFPulse.kr(freqRateEff, 0, 0.5).range(-1, 1),
		LFNoise1.kr(freqRateEff), LFNoise0.kr(freqRateEff)
	]);
	var rqLfo    = SelectX.kr(rqLfoShape.clip(0, 5.999),    [
		SinOsc.kr(rqRateEff),     LFTri.kr(rqRateEff),
		LFSaw.kr(rqRateEff),      LFPulse.kr(rqRateEff, 0, 0.5).range(-1, 1),
		LFNoise1.kr(rqRateEff),   LFNoise0.kr(rqRateEff)
	]);
	var slopeLfo = SelectX.kr(slopeLfoShape.clip(0, 5.999), [
		SinOsc.kr(slopeRateEff),  LFTri.kr(slopeRateEff),
		LFSaw.kr(slopeRateEff),   LFPulse.kr(slopeRateEff, 0, 0.5).range(-1, 1),
		LFNoise1.kr(slopeRateEff),LFNoise0.kr(slopeRateEff)
	]);
	var foldLfo  = SelectX.kr(foldLfoShape.clip(0, 5.999),  [
		SinOsc.kr(foldRateEff),   LFTri.kr(foldRateEff),
		LFSaw.kr(foldRateEff),    LFPulse.kr(foldRateEff, 0, 0.5).range(-1, 1),
		LFNoise1.kr(foldRateEff), LFNoise0.kr(foldRateEff)
	]);
	var fmIndexLfo = SelectX.kr(fmIndexLfoShape.clip(0, 5.999), [
		SinOsc.kr(fmIndexRateEff),   LFTri.kr(fmIndexRateEff),
		LFSaw.kr(fmIndexRateEff),    LFPulse.kr(fmIndexRateEff, 0, 0.5).range(-1, 1),
		LFNoise1.kr(fmIndexRateEff), LFNoise0.kr(fmIndexRateEff)
	]);

	// FM path: pre-summed audio-rate FM input * (smoothed) modulation index.
	// The result is in Hz and added linearly to the carrier (true linear FM,
	// not exponential like the freqLfo term). `fmIndexScale` is the global
	// "FM amount" master switch (default 0 -> FM silent); the per-filter
	// fmIndex baseline + spread already composed into `fmIndexEffBase`.
	var fmIdxScaleMul = Lag.kr(fmIndexScale.clip(0, 8), 0.05);
	var fmInput    = InFeedback.ar(fmInBus, 1);
	var fmIndexMod = (fmIndexEffBase + (fmIndexLfo * fmIndexLfoDepth * depthMul)).max(0);
	var fmHz       = fmInput * Lag.kr(fmIndexMod * fmIdxScaleMul, 0.02);

	// Carrier modulation: exponential LFO term (octave-shift) on top of the
	// baseline/spread-effective base, plus the linear FM term. All downstream
	// modulation composes naturally with the macros.
	var fBase   = freqEff * (2 ** (freqLfo * freqLfoDepth * depthMul));
	var fMod    = (fBase + fmHz).clip(20, 18000);
	var rqMod   = (rqEff + (rqLfo * rqLfoDepth * depthMul)).clip(0.001, 2);
	var slpMod  = (slopeEff - 1 + (slopeLfo * slopeLfoDepth * depthMul)).clip(0, 3);
	var foldMod = (foldEff + (foldLfo * foldLfoDepth * depthMul)).clip(0, 8);
	var foldGain = 1 + (foldMod * 4);

	var input  = InFeedback.ar(inBus, 1);
	var stages = Array.fill(4, 0);
	var sig = input;
	var staged, preFold, folded, safe;
	var stageGain = rqMod.sqrt.reciprocal.clip(0.5, 8);
	4.do({ |i|
		sig = BPF.ar(sig, fMod, rqMod) * stageGain;
		stages[i] = sig;
	});
	staged = SelectX.ar(slpMod, stages);
	preFold = (staged * amp).tanh;
	folded  = sin(preFold * foldGain * (pi/2));
	safe    = LeakDC.ar(folded);
	Out.ar(outBus, safe);
}).add;

// Mixer: simplified to a single SynthDef (no arity variants). Reads from
// a pre-summed input bus (upstream \fbEdge synths already wrote into it
// additively with their own gains+LFOs) and just amps the result.
SynthDef(\fbMixer, {
	var inBus  = \inBus.kr(0);
	var outBus = \outBus.kr(0);
	var amp    = \amp.kr(1);
	Out.ar(outBus, InFeedback.ar(inBus, 1) * amp);
}).add;

// Multiplier: still needs SEPARATE input buses since multiplication can't
// be pre-summed. Each \fbEdge into a \mult writes to its own dedicated bus.
(2..8).do({ |n|
	SynthDef(("fbMult_" ++ n).asSymbol, {
		var outBus = \outBus.kr(0);
		var ins    = \ins.kr(0 ! n);
		var amp    = \amp.kr(1);
		var sigs   = n.collect({ |i| InFeedback.ar(ins[i], 1) });
		// Multiplying many bounded signals stays bounded, but tanh+LeakDC
		// keeps it musical and stops DC accumulation.
		var prod   = sigs.reduce('*');
		Out.ar(outBus, LeakDC.ar((prod * amp).tanh));
	}).add;
});

// Stereo safety output. inBusL/inBusR are the masterL/masterR sink buses.
SynthDef(\fbMasterOut, { |inBusL = 0, inBusR = 0, amp = 0.7, ceiling = 0.85|
	var l = In.ar(inBusL, 1);
	var r = In.ar(inBusR, 1);
	var stereo = [l, r];
	stereo = LeakDC.ar(stereo);
	stereo = (stereo * amp).tanh;
	stereo = Limiter.ar(stereo, ceiling, 0.01);
	stereo = stereo.clip2(0.95);
	Out.ar(0, stereo);
}).add;

s.sync;
"--- 00-defs.scd: SynthDefs registered (noise, edge[LFO], bandpass, mixer, mult_2..8, masterOut) ---".postln;
)
