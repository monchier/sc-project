// SynthDefs for the matrix resonator bank.
//
// The bank is a fixed set of resonator NODES wired by a connection
// matrix. Unlike the `feedback` project (which rebuilds the graph for
// every topology change), here every node AND every possible edge is a
// persistent synth. An edge that's "off" simply has gain 0; toggling a
// matrix cell ramps its gain up/down. This makes connect/disconnect
// glitch-free -- no node is ever freed or re-created while you patch.
//
// Synths:
//   \mxNoise     : pink-noise excitation source (-> noiseBus).
//   \mxEdge      : one directed wire src.out -> dst.in, with its own
//                  (smoothed, optionally LFO'd) gain. Reads via
//                  InFeedback so cycles through the matrix are legal at a
//                  1-block (~1.3 ms) delay.
//   \mxStrike    : one-shot percussive exciter (noise / click / dust)
//                  fired into a node's input bus; frees itself.
//   \mxNode      : MODAL resonator bank (DynKlank, tuned partials) +
//                  wavefolder. This is the "filter + waveshaper" unit.
//                  Carries per-parameter baseline + spread macro controls
//                  so the global panel can sweep the whole bank at once.
//   \mxMasterOut : stereo safety output (LeakDC -> tanh -> Limiter -> clip).
//
// Execution order (groups, in order):
//   grpSource   -> \mxNoise
//   grpEdge     -> all \mxEdge synths (read out buses, write into the
//                  pre-summed node input buses / master sink buses)
//   grpInternal -> all \mxNode synths
//   grpMaster   -> \mxMasterOut
//
// Safety chain (defense in depth):
//   - tanh() inside every node -> bounds the in-loop signal to (-1, 1).
//   - LeakDC after the folder   -> stops DC drift from feedback.
//   - \mxEdge clips gain to [-3, 3].
//   - Master: LeakDC -> tanh -> Limiter -> clip2.

(
SynthDef(\mxNoise, { |outBus = 0, amp = 0.06|
	Out.ar(outBus, PinkNoise.ar(amp));
}).add;

// Strike: a one-shot percussive excitation fired into a node's input bus.
// Excites the node's modal resonators, which then ring at their pitches
// (a struck bell/bar). The synth frees itself when the envelope finishes.
//
//   outBus - the target node's INPUT bus (sums with edge writes).
//   amp    - burst level.
//   atk    - attack time (s).
//   dcy    - decay time (s).
//   curve  - envelope curvature, applied to both segments:
//              0   = linear
//              < 0 = exponential-ish (fast settle; e.g. -4 = natural pluck)
//              > 0 = logarithmic-ish (slow settle; e.g. +4)
//   type   - exciter character (hard-selected, no crossfade):
//              0 = noise burst  -> full, broadband strike (mallet)
//              1 = click        -> single impulse: purest, glassiest ring
//              2 = dust         -> a sprinkle of random grains (bubbly)
//   density- grain rate for the dust exciter (Hz).
//
// Default atk/dcy/curve give a "regular pulse": a short, snappy strike.
SynthDef(\mxStrike, { |outBus = 0, amp = 0.6, atk = 0.003, dcy = 0.25,
	curve = -4, type = 0, density = 220|
	var env = EnvGen.kr(Env.perc(atk, dcy, 1, curve), doneAction: 2);
	var noiseExc = WhiteNoise.ar(amp) * env;
	var dustExc  = Dust2.ar(density) * (amp * 1.5) * env;
	// Click is a single impulse at t0 -- not enveloped, so the attack
	// ramp can't zero it out; the resonator's own decay shapes the tail.
	var clickExc = Impulse.ar(0) * (amp * 6);
	var exc = Select.ar(type.clip(0, 2), [noiseExc, clickExc, dustExc]);
	Out.ar(outBus, exc);
}).add;

// Edge: an active wire between two buses. Reads via InFeedback so cycles
// work. Base `gain` is 0 when the matrix cell is off, or the cell's
// "on gain" when toggled on. `gainSpread` is repurposed as a GLOBAL
// edge-gain multiplier (the macro panel broadcasts it to every edge):
//   gainEff = (gainMean + gainBaseline) + (gain - gainMean) * gainSpread
// with gainMean = 0 and gainBaseline = 0 this is simply gain * gainSpread,
// so an off edge (gain 0) stays silent no matter the multiplier, and
// on edges scale together. The per-edge LFO adds motion on top.
SynthDef(\mxEdge, { |
	inBus = 0, outBus = 0, gain = 0,
	gainBaseline = 0, gainSpread = 1, gainMean = 0,
	gainLfoRate = 0.1, gainLfoDepth = 0, gainLfoShape = 0,
	lfoRateScale = 1, lfoDepthScale = 1
	|
	var rateMul   = Lag.kr(lfoRateScale.clip(0.01, 50), 0.05);
	var depthMul  = Lag.kr(lfoDepthScale.clip(0, 4), 0.05);
	var baseEff   = Lag.kr(gainBaseline.clip(-3, 3), 0.05);
	var spreadEff = Lag.kr(gainSpread.clip(0, 4), 0.08);
	var gainEff   = ((gainMean + baseEff) + ((gain - gainMean) * spreadEff)).clip(-3, 3);
	var rateEff   = gainLfoRate * rateMul;
	var lfo = SelectX.kr(gainLfoShape.clip(0, 5.999), [
		SinOsc.kr(rateEff),       LFTri.kr(rateEff),
		LFSaw.kr(rateEff),        LFPulse.kr(rateEff, 0, 0.5).range(-1, 1),
		LFNoise1.kr(rateEff),     LFNoise0.kr(rateEff)
	]);
	// Lag the toggle so connecting / disconnecting a cell fades rather
	// than clicks. 80 ms is slow enough to avoid zipper noise but fast
	// enough to feel responsive.
	var g    = (gainEff + (lfo * gainLfoDepth * depthMul)).clip(-3, 3);
	var gLag = Lag.kr(g, 0.08);
	Out.ar(outBus, InFeedback.ar(inBus, 1) * gLag);
}).add;

// Node: MODAL resonator bank (DynKlank) + wavefolder. This is the
// "filter + waveshaper" unit of the bank. Each node is a small bank of
// tuned resonators (partials) excited by its input bus -- struck with an
// impulse it rings like a bell/bar; fed noise it shimmers. This replaces
// the old single-band BPF cascade so each node alone is glassy/metallic.
//
//   inBus  - audio input bus (pre-summed by upstream edges / strikes).
//   freq   - fundamental of the partial series.
//   decay  - ring time (s, time to -60 dB) of the fundamental; higher
//            partials ring shorter. THIS is the crisp<->lush axis and is
//            decoupled from pitch (unlike a BPF's Q).
//   inharm - 0 = harmonic partials (1,2,3,4,5 -> mallet/marimba),
//            1 = inharmonic free-bar ratios (-> bell/metallic/glassy).
//   bright - partial amplitude tilt: 0 = dark (steep rolloff),
//            1 = bright (flat, more high partials).
//   amp    - in-loop gain pre-saturation.
//   fold   - wavefolder index (0 = soft clip, higher = more folds / grit).
//
// Per-parameter baseline + spread macros (driven from the global panel):
//   baseline -> shifts the bank mean for that param.
//                log params (freq, decay): multiplicative (default 1).
//                linear params (inharm, bright, fold): additive (default 0).
//   spread   -> scales each node's deviation from the mean.
//                0 -> every node collapses to (mean + baseline);
//                1 -> original per-node values (no-op);
//                >1 -> nodes diverge further.
// freq/decay interpolate in log space; inharm/bright/fold linear. The
// engine snapshots the bank means at build time and passes them in.
//
// Per-parameter LFOs (freq vibrato, inharm shimmer, fold drift) give the
// static bank motion; the global panel's LFO macros (lfoRateScale /
// lfoDepthScale) scale them all at once.
SynthDef(\mxNode, { |
	inBus = 0, outBus = 0,
	freq = 220, decay = 1.5, inharm = 0.3, bright = 0.4, amp = 0.5, fold = 0,
	freqBaseline   = 1, freqSpread   = 1,
	decayBaseline  = 1, decaySpread  = 1,
	inharmBaseline = 0, inharmSpread = 1,
	brightBaseline = 0, brightSpread = 1,
	foldBaseline   = 0, foldSpread   = 1,
	freqMean = 220, decayMean = 1.5, inharmMean = 0.3, brightMean = 0.4, foldMean = 0,
	freqLfoRate   = 0.1, freqLfoDepth   = 0, freqLfoShape   = 0,
	inharmLfoRate = 0.1, inharmLfoDepth = 0, inharmLfoShape = 4,
	foldLfoRate   = 0.1, foldLfoDepth   = 0, foldLfoShape   = 4,
	lfoRateScale = 1, lfoDepthScale = 1
	|
	var nPart = 5;
	var harm  = [1, 2, 3, 4, 5];                       // harmonic ratios
	var bar   = [1, 2.756, 5.404, 8.933, 13.344];      // free-bar (metallic)
	var rateMul  = Lag.kr(lfoRateScale.clip(0.01, 50), 0.05);
	var depthMul = Lag.kr(lfoDepthScale.clip(0, 4), 0.05);

	// Smoothed baseline / spread so the macro sliders don't zipper.
	var freqBaseEff    = Lag.kr(freqBaseline.clip(0.0625, 16), 0.05);
	var freqSpreadEff  = Lag.kr(freqSpread.clip(0, 4), 0.08);
	var decayBaseEff   = Lag.kr(decayBaseline.clip(0.05, 20), 0.05);
	var decaySpreadEff = Lag.kr(decaySpread.clip(0, 4), 0.08);
	var inhBaseEff     = Lag.kr(inharmBaseline.clip(-1, 1), 0.08);
	var inhSpreadEff   = Lag.kr(inharmSpread.clip(0, 4), 0.08);
	var brBaseEff      = Lag.kr(brightBaseline.clip(-1, 1), 0.08);
	var brSpreadEff    = Lag.kr(brightSpread.clip(0, 4), 0.08);
	var foldBaseEff    = Lag.kr(foldBaseline.clip(-5, 5), 0.08);
	var foldSpreadEff  = Lag.kr(foldSpread.clip(0, 4), 0.08);

	// Effective per-param values after baseline + spread.
	var freqEff  = (freqMean * freqBaseEff
		* ((freq.max(20) / freqMean.max(20)) ** freqSpreadEff)).clip(20, 12000);
	var decayEff = (decayMean * decayBaseEff
		* ((decay.max(0.01) / decayMean.max(0.01)) ** decaySpreadEff)).clip(0.02, 12);
	var inhEff   = ((inharmMean + inhBaseEff)
		+ ((inharm - inharmMean) * inhSpreadEff)).clip(0, 1);
	var brEff    = ((brightMean + brBaseEff)
		+ ((bright - brightMean) * brSpreadEff)).clip(0, 1);
	var foldEff  = ((foldMean + foldBaseEff)
		+ ((fold - foldMean) * foldSpreadEff)).clip(0, 5);

	var freqRateEff = freqLfoRate   * rateMul;
	var inhRateEff  = inharmLfoRate * rateMul;
	var foldRateEff = foldLfoRate   * rateMul;

	var freqLfo = SelectX.kr(freqLfoShape.clip(0, 5.999), [
		SinOsc.kr(freqRateEff),   LFTri.kr(freqRateEff),
		LFSaw.kr(freqRateEff),    LFPulse.kr(freqRateEff, 0, 0.5).range(-1, 1),
		LFNoise1.kr(freqRateEff), LFNoise0.kr(freqRateEff)
	]);
	var inhLfo  = SelectX.kr(inharmLfoShape.clip(0, 5.999), [
		SinOsc.kr(inhRateEff),    LFTri.kr(inhRateEff),
		LFSaw.kr(inhRateEff),     LFPulse.kr(inhRateEff, 0, 0.5).range(-1, 1),
		LFNoise1.kr(inhRateEff),  LFNoise0.kr(inhRateEff)
	]);
	var foldLfo = SelectX.kr(foldLfoShape.clip(0, 5.999), [
		SinOsc.kr(foldRateEff),   LFTri.kr(foldRateEff),
		LFSaw.kr(foldRateEff),    LFPulse.kr(foldRateEff, 0, 0.5).range(-1, 1),
		LFNoise1.kr(foldRateEff), LFNoise0.kr(foldRateEff)
	]);

	var fMod   = (freqEff * (2 ** (freqLfo * freqLfoDepth * depthMul))).clip(20, 12000);
	var inhMod = (inhEff + (inhLfo * inharmLfoDepth * depthMul)).clip(0, 1);
	var foldMod = (foldEff + (foldLfo * foldLfoDepth * depthMul)).clip(0, 8);
	var foldGain = 1 + (foldMod * 4);

	// Partial ratios morph harmonic <-> metallic by inharm.
	var ratios = nPart.collect({ |k| (harm[k] * (1 - inhMod)) + (bar[k] * inhMod) });
	var pFreqs = ratios.collect({ |r| (fMod * r).clip(20, 18000) });
	// Amplitude tilt: dark (steep) -> bright (flat). Normalised to unit sum.
	var tilt   = brEff.linlin(0, 1, 1.6, 0.15);
	var pAmps0 = harm.collect({ |h| h ** tilt.neg });
	var ampSum = pAmps0.sum;
	var pAmps  = pAmps0.collect({ |a| a / ampSum });
	// Higher partials ring shorter (r ** -0.7), like real bars/plates.
	var pDecays = ratios.collect({ |r| (decayEff * (r ** -0.7)).clip(0.02, 12) });

	var input = InFeedback.ar(inBus, 1);
	// A resonator's gain grows with its decay time, so a long-ringing bank
	// fed continuous input piles up energy and slams the limiter (killing
	// the headroom that makes it sound lush). Compensate: longer decay ->
	// lower make-up gain. Keeps perceived level roughly constant as the
	// decay macro sweeps crisp <-> lush.
	var decayComp = (0.6 / (decayEff + 0.3)).clip(0.12, 1.4);
	var resonated = DynKlank.ar(`[pFreqs, pAmps, pDecays], input) * decayComp;
	var preFold = (resonated * amp).tanh;
	var folded  = sin(preFold * foldGain * (pi/2));
	var safe    = LeakDC.ar(folded);
	Out.ar(outBus, safe);
}).add;

// Stereo safety output. inBusL/inBusR are the masterL/masterR sink buses.
SynthDef(\mxMasterOut, { |inBusL = 0, inBusR = 0, amp = 0.7, ceiling = 0.85|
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
"--- 00-defs.scd: SynthDefs registered (mxNoise, mxStrike, mxEdge, mxNode, mxMasterOut) ---".postln;
)
