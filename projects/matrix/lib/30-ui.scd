// Qt GUI for the matrix resonator bank.
//
// Two panels:
//   1. Connection matrix -- a grid of toggle cells. Rows are sources
//      (noise + nodes), columns are destinations (nodes + outL/outR).
//      Click a cell to connect src.out -> dst.in. Node self-cells are
//      blanked (no direct self-loops).
//   2. Macro panel -- global sliders that sweep every filter / waveshaper
//      at once (freq level, decay, inharmonicity, brightness, fold,
//      spread, motion) plus
//      a global edge-gain and LFO-rate control.
//
// Flow: establish connections in the matrix, then move the macros.
//
// Functions:
//   ~showUI.value / ~refreshUI.value -- open (rebuild) the window.
//   ~hideUI.value                    -- close it (audio keeps running).
//
// All GUI work is deferred onto AppClock (the lib loader runs on
// SystemClock / a Routine).

(
~uiWindow = ~uiWindow ? nil;

// --- colors -------------------------------------------------------------
~mxCol = (
	noise:   Color.new255( 80, 200, 120),
	node:    Color.new255( 90, 150, 220),
	out:     Color.new255(170, 170, 170),
	cellOff: Color.gray(0.20),
	onNode:  Color.new255( 70, 140, 220),
	onOut:   Color.new255( 80, 180, 120),
	blank:   Color.gray(0.13)
);

// Pretty label for an id (\noise -> "noise", \outL -> "L", \n3 -> "n3").
~mxLabelFor = { |id|
	switch (id,
		\noise, { "noise" },
		\outL,  { "L" },
		\outR,  { "R" },
		{ id.asString }
	);
};

// Compact horizontal macro slider returning (view:, apply:) so the reset
// button can drive it programmatically. Mirrors feedback's ~uiSliderRowH.
// NB: access the returned closure via bracket syntax row[\apply] -- dot
// syntax on an Event auto-applies a stored Function with the Event as the
// argument, which would break the slider's apply closure.
~mxSliderRow = { |label, spec, initVal, action, labelWidth = 170|
	var view   = View();
	var lbl     = StaticText().string_(label).align_(\left)
		.stringColor_(Color.gray(0.85)).font_(Font("Helvetica", 11))
		.fixedWidth_(labelWidth);
	var slider = Slider().orientation_(\horizontal);
	var nb     = NumberBox().align_(\center).fixedWidth_(64)
		.stringColor_(Color.white).normalColor_(Color.white)
		.background_(Color.gray(0.22));
	var apply  = { |val|
		var v = val.clip(spec.minval, spec.maxval);
		slider.value = spec.unmap(v);
		nb.value     = v.round(0.0001);
		action.value(v);
	};
	slider.action = { |s| apply.value(spec.map(s.value)) };
	nb.action     = { |n| apply.value(n.value) };
	slider.value  = spec.unmap(initVal.clip(spec.minval, spec.maxval));
	nb.value      = initVal.round(0.0001);
	view.fixedHeight = 26;
	view.layout = HLayout(lbl, slider, nb).spacing_(6).margins_(0);
	(view: view, apply: apply, default: initVal);
};

~showUI = {
	if (~mx.isNil) {
		"~showUI: no bank built yet (run the scene first)".warn;
	} {
		{
			var win, header, matrixView, strikeView, macroView;
			var srcIds   = ~mx[\srcIds];
			var dstIds   = ~mx[\dstIds];
			var nodeIds  = ~mx[\nodeIds];
			var cellW    = 34, cellH = 28, hdrW = 56;
			var cellButtons = ();          // src -> (dst -> Button)
			var macroRows   = [];          // list of (view:, apply:, default:)
			var winW = max(620, (dstIds.size * (cellW + 3)) + hdrW + 60);
			var winH = 760;

			if (~uiWindow.notNil and: { ~uiWindow.isClosed.not }) {
				~uiWindow.close;
			};

			win = Window("matrix resonator bank", Rect(120, 80, winW, winH));
			win.view.background = Color.gray(0.12);
			win.onClose = { ~uiWindow = nil };

			// --- header ---
			header = View();
			header.fixedHeight = 28;
			header.layout = HLayout(
				StaticText().string_("connection matrix  (src row -> dst col)")
					.stringColor_(Color.gray(0.7)).font_(Font("Helvetica", 12, true)),
				nil,
				Button().states_([["clear matrix", Color.white, Color.new255(120, 80, 40)]])
					.action_({
						~clearMatrix.value;
						cellButtons.keysValuesDo({ |src, row|
							row.keysValuesDo({ |dst, btn| btn.value = 0 });
						});
					}),
				Button().states_([["reset macros", Color.white, Color.new255(50, 110, 80)]])
					.action_({
						macroRows.do({ |r| r[\apply].value(r[\default]) });
						~resetMacros.value;
					}),
				Button().states_([["panic", Color.white, Color.new255(180, 60, 60)]])
					.action_({ ~mxPanic.value; { ~uiWindow.close }.defer })
			);

			// --- connection matrix grid ---
			// Built as a VLayout of HLayout rows (one row View per
			// source). GridLayout proved unreliable here, so we use the
			// same nested-layout approach as the rest of the app. Each
			// row is a fixed-height View; a trailing `nil` in every
			// HLayout left-aligns the fixed-size cells, and a trailing
			// `nil` in the VLayout top-aligns the rows.
			block({
				var rowViews = [];

				// Header row: corner + destination column labels.
				var headerCells = [
					StaticText().string_("in \\ out").align_(\center)
						.stringColor_(Color.gray(0.5)).font_(Font("Helvetica", 9))
						.fixedSize_(Size(hdrW, cellH))
				];
				dstIds.do({ |dst|
					var tint = if ((dst == \outL) or: { dst == \outR }) { ~mxCol[\out] } { ~mxCol[\node] };
					headerCells = headerCells.add(
						StaticText().string_(~mxLabelFor.(dst)).align_(\center)
							.stringColor_(tint).font_(Font("Helvetica", 11, true))
							.fixedSize_(Size(cellW, cellH))
					);
				});
				block({
					var hv = View().fixedHeight_(cellH);
					hv.layout = HLayout(*(headerCells ++ [nil])).spacing_(3).margins_(0);
					rowViews = rowViews.add(hv);
				});

				// One row per source.
				srcIds.do({ |src|
					var rowTint = if (src == \noise) { ~mxCol[\noise] } { ~mxCol[\node] };
					var cells = [
						StaticText().string_(~mxLabelFor.(src)).align_(\center)
							.stringColor_(rowTint).font_(Font("Helvetica", 11, true))
							.fixedSize_(Size(hdrW, cellH))
					];
					var rv;
					cellButtons[src] = ();
					dstIds.do({ |dst|
						var cell;
						if (src == dst) {
							// Node self-cell: blanked.
							cell = StaticText().string_("").align_(\center)
								.background_(~mxCol[\blank])
								.fixedSize_(Size(cellW, cellH));
						} {
							var onCol = if ((dst == \outL) or: { dst == \outR }) {
								~mxCol[\onOut]
							} { ~mxCol[\onNode] };
							var btn = Button()
								.states_([
									[ "",  Color.white, ~mxCol[\cellOff] ],
									[ "+", Color.white, onCol ]
								])
								.fixedSize_(Size(cellW, cellH))
								.action_({ |b| ~setEdge.(src, dst, b.value == 1) });
							btn.value = if (~isEdgeOn.(src, dst)) { 1 } { 0 };
							cellButtons[src][dst] = btn;
							cell = btn;
						};
						cells = cells.add(cell);
					});
					rv = View().fixedHeight_(cellH);
					rv.layout = HLayout(*(cells ++ [nil])).spacing_(3).margins_(0);
					rowViews = rowViews.add(rv);
				});

				matrixView = View();
				matrixView.background = Color.gray(0.14);
				matrixView.layout = VLayout(*(rowViews ++ [nil])).spacing_(3).margins_(6);
				// Fix the panel height to its content so it doesn't fight
				// the macro panel for vertical space in the window VLayout.
				matrixView.fixedHeight = (rowViews.size * (cellH + 3)) + 14;
			});

			// --- strike panel ---
			// One momentary button per node fires a percussive excitation
			// into that node's input (a struck-resonator "ping"). Below
			// the buttons, the shared strike-envelope controls: attack,
			// decay, level, and a linear / exp / log shape selector.
			strikeView = View();
			strikeView.background = Color.gray(0.16);
			block({
				var lbl = { |s|
					StaticText().string_(s).stringColor_(Color.gray(0.78))
						.font_(Font("Helvetica", 12, true)).fixedHeight_(20)
				};
				var strikeBtns, shapeBtn, exciterBtn, rAtk, rDcy, rAmp;
				var strikeCol = Color.new255(220, 160, 70);

				strikeBtns = nodeIds.collect({ |id|
					Button()
						.states_([[~mxLabelFor.(id), Color.white, strikeCol]])
						.fixedSize_(Size(cellW + 6, cellH))
						.action_({ ~strike.(id) })
				});
				strikeBtns = strikeBtns.add(
					Button()
						.states_([["all", Color.white, Color.new255(200, 110, 50)]])
						.fixedSize_(Size(cellW + 12, cellH))
						.action_({ ~strikeAll.value })
				);

				// Shape: a 3-state cycle button. Maps to the Env curve value:
				// linear (0), exponential (-4), logarithmic (+4).
				shapeBtn = Button()
					.states_([
						["shape: lin", Color.white, Color.gray(0.30)],
						["shape: exp", Color.white, Color.new255(150, 90, 200)],
						["shape: log", Color.white, Color.new255(90, 140, 200)]
					])
					.fixedSize_(Size(110, 24))
					.action_({ |b| ~mxStrikeCurve = [0, -4, 4][b.value] });
				// Reflect the current ~mxStrikeCurve in the button state.
				shapeBtn.value = switch (~mxStrikeCurve.sign, -1, { 1 }, 1, { 2 }, { 0 });

				// Exciter: noise (mallet) / click (glassy) / dust (bubbly).
				exciterBtn = Button()
					.states_([
						["exciter: noise", Color.white, Color.new255(150, 110, 60)],
						["exciter: click", Color.white, Color.new255(90, 160, 170)],
						["exciter: dust",  Color.white, Color.new255(170, 130, 70)]
					])
					.fixedSize_(Size(130, 24))
					.action_({ |b| ~mxStrikeType = b.value });
				exciterBtn.value = ~mxStrikeType.clip(0, 2).asInteger;

				rAtk = ~mxSliderRow.("attack (s)",
					ControlSpec(0.0005, 0.5, \exp, 0, 0.003), ~mxStrikeAtk,
					{ |v| ~mxStrikeAtk = v });
				rDcy = ~mxSliderRow.("decay (s)",
					ControlSpec(0.02, 4, \exp, 0, 0.25), ~mxStrikeDcy,
					{ |v| ~mxStrikeDcy = v });
				rAmp = ~mxSliderRow.("strike level",
					ControlSpec(0, 1, \lin, 0, 0.6), ~mxStrikeAmp,
					{ |v| ~mxStrikeAmp = v });

				strikeView.layout = VLayout(
					lbl.value("strike (excite a node -> route it to L/R to hear it)"),
					View().fixedHeight_(cellH).layout_(
						HLayout(*(strikeBtns ++ [nil])).spacing_(3).margins_(0)
					),
					rAtk[\view], rDcy[\view], rAmp[\view],
					View().fixedHeight_(26).layout_(
						HLayout(
							StaticText().string_("shape / exciter").align_(\left)
								.stringColor_(Color.gray(0.85)).font_(Font("Helvetica", 11))
								.fixedWidth_(170),
							shapeBtn, exciterBtn, nil
						).spacing_(6).margins_(0)
					),
					nil
				).spacing_(5).margins_(8);
				strikeView.fixedHeight = (cellH + 26) + (3 * 26) + 26 + 40;
			});

			// --- macro panel ---
			macroView = View();
			macroView.background = Color.gray(0.16);
			block({
				var lbl = { |s|
					StaticText().string_(s).stringColor_(Color.gray(0.78))
						.font_(Font("Helvetica", 12, true)).fixedHeight_(20)
				};
				var rFreq, rDecay, rInharm, rBright, rFold, rSpread, rMotion, rEdge, rLfo;

				rFreq = ~mxSliderRow.("freq level (x)",
					ControlSpec(0.25, 4, \exp, 0, 1), 1,
					{ |v| ~setAllNodes.(\freqBaseline, v) });
				rDecay = ~mxSliderRow.("decay / ring time (x)",
					ControlSpec(0.1, 6, \exp, 0, 1), 1,
					{ |v| ~setAllNodes.(\decayBaseline, v) });
				rInharm = ~mxSliderRow.("inharmonicity (0 wood -> 1 metal)",
					ControlSpec(-1, 1, \lin, 0.01, 0), 0,
					{ |v| ~setAllNodes.(\inharmBaseline, v) });
				rBright = ~mxSliderRow.("brightness (dark -> bright)",
					ControlSpec(-1, 1, \lin, 0.01, 0), 0,
					{ |v| ~setAllNodes.(\brightBaseline, v) });
				rFold = ~mxSliderRow.("fold / waveshaper (+)",
					ControlSpec(0, 5, \lin, 0.01, 0), 0,
					{ |v| ~setAllNodes.(\foldBaseline, v) });
				rSpread = ~mxSliderRow.("spread (0 = unison, 1 = as-is)",
					ControlSpec(0, 3, \lin, 0, 1), 1,
					{ |v| ~setSpread.(v) });
				rMotion = ~mxSliderRow.("motion (LFO depth)",
					ControlSpec(0, 1, \lin, 0, 0), 0,
					{ |v| ~setMotion.(v) });
				rEdge = ~mxSliderRow.("edge gain (x)",
					ControlSpec(0, 3, \lin, 0, 1), 1,
					{ |v| ~setAllEdges.(\gainSpread, v) });
				rLfo = ~mxSliderRow.("LFO rate (x)",
					ControlSpec(0.05, 20, \exp, 0, 1), 1,
					{ |v| ~setAllNodes.(\lfoRateScale, v); ~setAllEdges.(\lfoRateScale, v) });

				macroRows = [rFreq, rDecay, rInharm, rBright, rFold, rSpread, rMotion, rEdge, rLfo];

				macroView.layout = VLayout(
					lbl.value("modal resonator macros (sweep the whole bank)"),
					rFreq[\view], rDecay[\view], rInharm[\view], rBright[\view],
					rFold[\view], rSpread[\view], rMotion[\view],
					lbl.value("routing macros"),
					rEdge[\view], rLfo[\view],
					nil
				).spacing_(5).margins_(8);
			});

			win.layout = VLayout(
				header,
				matrixView,
				strikeView,
				macroView
			).margins_(10).spacing_(8);

			win.front;
			~uiWindow = win;
		}.defer;
	};
	nil
};

~refreshUI = ~showUI;

~hideUI = {
	if (~uiWindow.notNil and: { ~uiWindow.isClosed.not }) {
		{ ~uiWindow.close }.defer;
	};
	~uiWindow = nil;
};

// Auto-open ~0.3 s after this file loads so the bank is already running.
{ 0.3.wait; ~showUI.value; nil }.fork(AppClock);

"--- 30-ui.scd: ~showUI / ~refreshUI / ~hideUI ready (auto-opening) ---".postln;
)
