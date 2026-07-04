// Qt GUI for the feedback grid.
//
// Auto-opens after the scene loads. Shows the current topology as a layered
// graph and gives each filter a freq / rq / slope slider that writes to the
// running synth via ~grid.nodes[id].synth.set(...).
//
// Functions defined here:
//   ~showUI.value      -- open the window (or refresh if already open).
//   ~hideUI.value      -- close the window.
//   ~refreshUI.value   -- same as ~showUI; call after rebuilding the grid
//                         (~makeGrid / ~randomGrid) so the controls bind to
//                         the new synths.
//
// All GUI calls are dispatched through .defer so they always run on AppClock
// regardless of which thread invoked them (lib loader uses SystemClock).

(
~uiNodeColors = (
	source: Color.new255( 80, 200, 120),
	filter: Color.new255( 90, 150, 220),
	mixer:  Color.new255(230, 180,  80),
	mult:   Color.new255(220, 100, 100),
	sink:   Color.new255(170, 170, 170)
);

// Node box geometry shared by layout + drawing.
~uiBoxHW = 38;
~uiBoxHH = 18;

// Assign each node a (x, y) in the topology canvas. Columns by node type
// (source -> filter -> mixer/mult -> sink), in declaration order so the
// stacking is reproducible across runs.
~layoutTopology = { |grid, canvasW = 1060, canvasH = 380|
	var positions   = ();
	var nodeList    = grid[\nodeList];
	var sourceIds   = [\noise];
	var filterIds   = nodeList.select({ |n| n[\type] == \filter }).collect({ |n| n[\id] });
	var midIds      = nodeList.select({ |n| (n[\type] == \mixer) or: { n[\type] == \mult } })
	                          .collect({ |n| n[\id] });
	var sinkIds     = [\outL, \outR];
	var columns     = [sourceIds, filterIds, midIds, sinkIds];
	var colX        = [60, canvasW * 0.32, canvasW * 0.62, canvasW - 60];
	columns.do({ |ids, colIdx|
		var n = ids.size;
		ids.do({ |id, i|
			var y = ((i + 1) * canvasH / (n + 1));
			positions[id] = Point(colX[colIdx], y);
		});
	});
	positions
};

// Shrink an edge so its endpoints sit exactly on the source/destination box
// boundaries rather than at the box centers (otherwise lines disappear into
// the boxes and it's unclear what's connected to what).
~uiTrimToBox = { |p1, p2|
	var dx = p2.x - p1.x, dy = p2.y - p1.y;
	var len = (dx * dx + dy * dy).sqrt;
	if (len < 0.001) {
		[p1, p2]
	} {
		var ux = dx / len, uy = dy / len;
		// Distance along the line from center to where it exits an axis-aligned
		// box with half-width ~uiBoxHW and half-height ~uiBoxHH.
		var t = min(~uiBoxHW / ux.abs.max(1e-6), ~uiBoxHH / uy.abs.max(1e-6));
		[ p1 + Point(ux * t, uy * t), p2 - Point(ux * t, uy * t) ]
	}
};

~drawTopology = { |grid, positions, canvasH = 380|
	Pen.smoothing = true;

	// --- Edges --------------------------------------------------------------
	// Three styles:
	//   gray  : forward audio edge (signal flow left -> right)
	//   red   : backward / feedback audio edge (curved arc)
	//   amber : audio-rate linear FM edge (curved arc, dashed-ish via gap)
	grid.edges.do({ |e|
		var src = e[0], dst = e[1], gain = e[2];
		var opts = if (e.size > 3 and: { e[3].isKindOf(Event) }) { e[3] } { () };
		var port = opts[\port] ? \audio;
		var p1 = positions[src], p2 = positions[dst];
		if (p1.notNil and: { p2.notNil }) {
			Pen.use({
				var trimmed   = ~uiTrimToBox.(p1, p2);
				var a         = trimmed[0], b = trimmed[1];
				var isFm      = (port == \fm);
				var goingBack = p2.x <= p1.x;
				var dx        = b.x - a.x, dy = b.y - a.y;
				var len       = (dx * dx + dy * dy).sqrt.max(1e-6);
				var ux        = dx / len, uy = dy / len;
				// Perpendicular unit vector (rotated +90 deg).
				var perp      = Point(uy.neg, ux);
				var color     = if (isFm) {
					Color.new255(240, 200, 70, 230)
				} {
					if (goingBack) {
						Color.new255(255, 110, 110, 220)
					} { Color.gray(0.72, 0.85) };
				};

				Pen.strokeColor = color;
				Pen.width       = 0.9 + (gain.abs * 2.5);

				if (isFm or: { goingBack }) {
					// Curve FM and feedback edges sideways so they're
					// visually separated from any forward edge between
					// the same pair. FM edges curve the *other* way from
					// feedback edges so a feedback FM edge between two
					// nodes is still distinguishable from a feedback
					// audio edge.
					var mid     = (a + b) * 0.5;
					var bend    = if (isFm) { 35.neg } { 55 };
					var control = mid + (perp * bend);
					Pen.moveTo(a);
					Pen.quadCurveTo(b, control);
					Pen.stroke;
				} {
					Pen.line(a, b);
					Pen.stroke;
				};

				// Arrowhead at the destination, perpendicular wings on the
				// trimmed line direction. FM arrows are diamond-shaped to
				// further distinguish them.
				if (len > 12) {
					var head = b - Point(ux * 9, uy * 9);
					Pen.fillColor = color;
					if (isFm) {
						var tail = b - Point(ux * 14, uy * 14);
						Pen.moveTo(b);
						Pen.lineTo(head + (perp * 3));
						Pen.lineTo(tail);
						Pen.lineTo(head - (perp * 3));
						Pen.lineTo(b);
						Pen.fill;
					} {
						Pen.moveTo(b);
						Pen.lineTo(head + (perp * 4));
						Pen.lineTo(head - (perp * 4));
						Pen.lineTo(b);
						Pen.fill;
					};
				};
			});
		};
	});

	// --- Nodes (drawn on top so edges visually terminate at box edges) ------
	grid.nodes.keysValuesDo({ |id, n|
		var p = positions[id];
		if (p.notNil) {
			Pen.use({
				var rect    = Rect.aboutPoint(p, ~uiBoxHW, ~uiBoxHH);
				var fillCol = ~uiNodeColors[n[\type]] ? Color.gray(0.5);
				Pen.color = fillCol;
				Pen.fillRect(rect);
				Pen.color = Color.white;
				Pen.width = 1;
				Pen.strokeRect(rect);
				Pen.stringCenteredIn(
					id.asString,
					rect,
					Font("Helvetica", 12, true),
					Color.white
				);
			});
		};
	});

	// --- Legend in bottom-left corner --------------------------------------
	// y0 follows the canvas height so the legend sits in the bottom-left
	// even when the topology is rendered onto a taller scroll canvas.
	Pen.use({
		var dy = 14;
		var x  = 10;
		var y0 = canvasH - 34;
		var items = [
			["forward edge (signal flow)",          Color.gray(0.72, 0.85)],
			["backward / feedback edge",            Color.new255(255, 110, 110, 220)],
			["audio-rate linear FM edge",           Color.new255(240, 200,  70, 230)]
		];
		items.do({ |item, i|
			var label = item[0], col = item[1];
			Pen.strokeColor = col;
			Pen.width = 2;
			Pen.line(Point(x, y0 + (i * dy)), Point(x + 24, y0 + (i * dy)));
			Pen.stroke;
			Pen.stringAtPoint(
				label,
				Point(x + 30, y0 + (i * dy) - 6),
				Font("Helvetica", 10),
				Color.gray(0.85)
			);
		});
	});
};

// A compact preset button: applies `action` on click and styles itself
// consistently with the rest of the macro panel.
~uiPresetButton = { |label, action, tint|
	var col = tint ? Color.new255(70, 90, 120);
	Button()
		.states_([[ label, Color.white, col ]])
		.action_({ action.value })
		.fixedHeight_(22)
};

// Build a vertical column: [label, slider, numberbox] that maps via a ControlSpec.
~uiSliderColumn = { |label, spec, initVal, action|
	var view   = View();
	var lbl    = StaticText().string_(label).align_(\center)
		.stringColor_(Color.gray(0.85)).font_(Font("Helvetica", 11));
	var slider = Slider().orientation_(\horizontal);
	var nb     = NumberBox().align_(\center).fixedWidth_(70)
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
	view.layout   = VLayout(lbl, slider, nb).spacing_(2).margins_(2);
	view
};

// Compact horizontal slider for macro / global rows where vertical space
// is at a premium: [ label .... | slider .................... | numberbox ].
// Returns a fixed-height view so the parent VLayout can't squash it down to
// an unclickable strip.
~uiSliderRow = { |label, spec, initVal, action, labelWidth = 150|
	var view   = View();
	var lbl    = StaticText().string_(label).align_(\left)
		.stringColor_(Color.gray(0.85)).font_(Font("Helvetica", 11))
		.fixedWidth_(labelWidth);
	var slider = Slider().orientation_(\horizontal);
	var nb     = NumberBox().align_(\center).fixedWidth_(70)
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
	view
};

// Compact "baseline + spread" row for the per-parameter macro panel.
// Renders:  [paramLabel | base-slider | base-nb | spread-slider | spread-nb]
// in a fixed-height view so the macro VLayout can't squash it. Each
// slider has its own ControlSpec, init value, and action closure; the
// action receives the mapped numeric value (not the slider 0..1 raw).
//
// Returns an Event with three keys:
//   [\view]        - the View to drop into a layout
//   [\applyBase]   - Function: |val| snap the base slider to `val` and
//                    invoke baseAction(val). Used by reset / preset
//                    buttons to drive the slider visually.
//   [\applySpread] - same, for the spread slider.
// IMPORTANT: invoke via bracket notation (`row[\applyBase].value(0)`),
// NOT dot syntax -- SC's Event auto-applies a stored Function and would
// pass the whole Event in as `val`, breaking the closure. Same gotcha
// as ~uiSliderRowH below.
~uiBaselineSpreadRow = { |
		paramLabel,
		baseSpec, baseInit, baseAction,
		spreadSpec, spreadInit, spreadAction,
		labelWidth = 70
	|
	var view       = View();
	var lbl        = StaticText().string_(paramLabel ++ ":").align_(\right)
		.stringColor_(Color.gray(0.85)).font_(Font("Helvetica", 11))
		.fixedWidth_(labelWidth);
	var baseLbl    = StaticText().string_("base").align_(\right)
		.stringColor_(Color.gray(0.55)).font_(Font("Helvetica", 9))
		.fixedWidth_(34);
	var baseSlider = Slider().orientation_(\horizontal);
	var baseNb     = NumberBox().align_(\center).fixedWidth_(56)
		.stringColor_(Color.white).normalColor_(Color.white)
		.background_(Color.gray(0.22));
	var sprLbl     = StaticText().string_("spread").align_(\right)
		.stringColor_(Color.gray(0.55)).font_(Font("Helvetica", 9))
		.fixedWidth_(44);
	var sprSlider  = Slider().orientation_(\horizontal);
	var sprNb      = NumberBox().align_(\center).fixedWidth_(50)
		.stringColor_(Color.white).normalColor_(Color.white)
		.background_(Color.gray(0.22));
	var applyBase  = { |val|
		var v = val.clip(baseSpec.minval, baseSpec.maxval);
		baseSlider.value = baseSpec.unmap(v);
		baseNb.value     = v.round(0.0001);
		baseAction.value(v);
	};
	var applySpr   = { |val|
		var v = val.clip(spreadSpec.minval, spreadSpec.maxval);
		sprSlider.value = spreadSpec.unmap(v);
		sprNb.value     = v.round(0.0001);
		spreadAction.value(v);
	};
	baseSlider.action = { |s| applyBase.value(baseSpec.map(s.value)) };
	baseNb.action     = { |n| applyBase.value(n.value) };
	sprSlider.action  = { |s| applySpr.value(spreadSpec.map(s.value)) };
	sprNb.action      = { |n| applySpr.value(n.value) };
	baseSlider.value  = baseSpec.unmap(baseInit.clip(baseSpec.minval, baseSpec.maxval));
	baseNb.value      = baseInit.round(0.0001);
	sprSlider.value   = spreadSpec.unmap(spreadInit.clip(spreadSpec.minval, spreadSpec.maxval));
	sprNb.value       = spreadInit.round(0.0001);
	view.fixedHeight = 26;
	view.layout = HLayout(
		lbl,
		baseLbl, baseSlider, baseNb,
		sprLbl,  sprSlider,  sprNb
	).spacing_(4).margins_(0);
	(view: view, applyBase: applyBase, applySpread: applySpr)
};

// Same as ~uiSliderRow but returns (view: ..., apply: |v| ...) so a
// preset button row can move the slider programmatically (e.g. "off"
// snaps a scale slider to 0, "crazy" snaps it to 4).
//
// USAGE NOTE: always access the returned values with BRACKET notation:
//   handle = ~uiSliderRowH.(...);
//   handle[\view]            -- the View to put in your layout
//   handle[\apply].value(x)  -- move the slider to x
// Do NOT use dot notation (`handle.apply.value(x)`): Event auto-applies
// the stored value when it's a Function, calling the apply closure with
// the Event as `val` and crashing in ControlSpec:unmap with
// "Message 'round' not understood / RECEIVER: nil".
~uiSliderRowH = { |label, spec, initVal, action, labelWidth = 150|
	var view   = View();
	var lbl    = StaticText().string_(label).align_(\left)
		.stringColor_(Color.gray(0.85)).font_(Font("Helvetica", 11))
		.fixedWidth_(labelWidth);
	var slider = Slider().orientation_(\horizontal);
	var nb     = NumberBox().align_(\center).fixedWidth_(70)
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
	(view: view, apply: apply)
};

~uiWindow = ~uiWindow ? nil;

~showUI = {
	if (~grid.isNil) {
		"WARN: no ~grid; load a scene before opening the UI".warn;
	} {
		{
			var win, topoView, topoScroll, ctlView, ctlScroll, headerView;
			var macroView, macroScroll, macroToggle;
			var topoToggle, resetButton;
			var filters       = ~grid.nodeList.select({ |n| n[\type] == \filter });
			var nodeCount     = ~grid.nodeList.size;
			// Visible region for the topology; the inner canvas can be
			// taller for big grids and the user scrolls within the panel.
			var topoViewportH = 280;
			// Canvas height grows with the number of internal nodes so the
			// filter column doesn't get cramped; minimum 380 so small
			// grids still get the comfortable original layout.
			var topoCanvasH   = max(380, ((filters.size + 2) * 64) + 60);
			var winWidth      = 1280;
			var rowHeight     = 92;
			// Visible region for the macro panel; the inner canvas is
			// much taller (per-param baseline+spread rows add up), so the
			// user scrolls within the panel.
			var macroViewportH = 280;
			// Inner canvas height; updated to fit all the macro rows we
			// pack into it below.
			var macroCanvasH   = 720;
			var ctlNaturalH   = filters.size * rowHeight;
			// Subtract a bit for the vertical scroll bar so the layout
			// inside the topo canvas doesn't get cut off.
			var topoCanvasW   = winWidth - 60;
			var macroCanvasW  = winWidth - 60;
			var winHeight     = topoViewportH + macroViewportH + (3 * rowHeight) + 100;
			var positions     = ~layoutTopology.(~grid, topoCanvasW, topoCanvasH);

			if (~uiWindow.notNil and: { ~uiWindow.isClosed.not }) {
				~uiWindow.close;
			};

			win = Window("feedback grid", Rect(60, 60, winWidth, winHeight));
			win.view.background = Color.gray(0.12);
			win.onClose = { ~uiWindow = nil };

			topoView = UserView();
			topoView.minSize    = Size(topoCanvasW, topoCanvasH);
			topoView.background = Color.gray(0.18);
			topoView.drawFunc   = { ~drawTopology.(~grid, positions, topoCanvasH) };

			topoScroll = ScrollView();
			topoScroll.background = Color.gray(0.18);
			topoScroll.hasHorizontalScroller = false;
			topoScroll.autohidesScrollers   = false;
			topoScroll.fixedHeight = topoViewportH;
			topoScroll.canvas = topoView;

			// Two-state toggle: show / hide the topology panel. Hiding
			// collapses the scroll viewport so the macro + per-filter
			// areas get the freed space.
			topoToggle = Button()
				.states_([
					[ "hide topology", Color.white, Color.gray(0.30) ],
					[ "show topology", Color.white, Color.gray(0.40) ]
				])
				.action_({ |btn|
					if (btn.value == 1) {
						topoScroll.visible = false;
						topoScroll.fixedHeight = 0;
					} {
						topoScroll.visible = true;
						topoScroll.fixedHeight = topoViewportH;
					};
				});

			// Two-state toggle: show / hide the macro panel. The panel
			// is tall (per-param baseline+spread for every filter param
			// plus per-edge-type gain rows), so hiding it gives the
			// per-filter sliders more vertical room.
			macroToggle = Button()
				.states_([
					[ "hide macros", Color.white, Color.gray(0.30) ],
					[ "show macros", Color.white, Color.gray(0.40) ]
				])
				.action_({ |btn|
					if (btn.value == 1) {
						macroScroll.visible = false;
						macroScroll.fixedHeight = 0;
					} {
						macroScroll.visible = true;
						macroScroll.fixedHeight = macroViewportH;
					};
				});

			// One-click "set every macro back to its identity value" so
			// you can dial things back to "as-generated + FM off" without
			// touching individual sliders. Its .action is assigned at
			// the bottom of the macro block (where the row variables are
			// in scope); we only allocate the Button here so the header
			// layout can reference it. Identity values per row:
			//   LFO scales:   rate=1, depth=1
			//   Filter params (log):    freqBaseline=1, rqBaseline=1
			//   Filter params (linear): slopeBaseline=0, foldBaseline=0,
			//                           fmIndexBaseline=0
			//   All spreads:  1
			//   Edge gains:   audioBaseline=0, fmBaseline=0
			//   FM master:    fmIndexScale=0 (boot default = off)
			resetButton = Button()
				.states_([["reset macros", Color.white, Color.new255(50, 110, 80)]]);

			headerView = View();
			headerView.layout = HLayout(
				StaticText().string_("feedback grid")
					.stringColor_(Color.gray(0.7))
					.font_(Font("Helvetica", 11)),
				nil,
				StaticText().string_("rebuild:")
					.stringColor_(Color.gray(0.55))
					.font_(Font("Helvetica", 10)),
				// Live topology rebuild: random grid (same shape as
				// boot-time ~randomGrid, fresh seed each click). Tears
				// down the current grid, builds the new one, refreshes
				// the window so the topology view and slider bindings
				// follow the new synths.
				Button().states_([["random", Color.white, Color.gray(0.30)]])
					.action_({
						~fbLastTopology = \random;
						~fbSpec = ~randomGrid.(
							numFilters: 6, numMixers: 2, numMults: 0,
							seed: Date.getDate.rawSeconds.asInteger
						);
						~printGrid.(~fbSpec);
						~grid = ~makeGrid.(~fbSpec[\nodes], ~fbSpec[\edges]);
						~refreshUI.value;
					}),
				// Same, but a cyclic ring (f1->f2->...->fN->f1, plus a
				// noise -> f1 excitation edge by default). FM topology
				// is opt-in via the REPL (~ringGrid.(includeFm: true))
				// so the ring stays a clean cycle from the UI button.
				Button().states_([["ring", Color.white, Color.gray(0.30)]])
					.action_({
						~fbLastTopology = \ring;
						~fbSpec = ~ringGrid.(
							numFilters:   6,
							includeNoise: true,
							includeFm:    false,
							seed: Date.getDate.rawSeconds.asInteger
						);
						~printGrid.(~fbSpec);
						~grid = ~makeGrid.(~fbSpec[\nodes], ~fbSpec[\edges]);
						~refreshUI.value;
					}),
				topoToggle,
				macroToggle,
				resetButton,
				Button().states_([["panic", Color.white, Color.new255(180, 60, 60)]])
					.action_({ ~panic.value; { ~uiWindow.close }.defer })
			);
			headerView.fixedHeight = 28;

			// --- Macro panel ------------------------------------------------
			// Sections (top-to-bottom inside a scrollable canvas):
			//   (1) LFO macros        : rate/depth scale + shape/speed/depth
			//                           presets, broadcasting to every LFO
			//                           in the grid.
			//   (2) Filter / waveshaper baseline+spread :
			//                           one row per param (freq, rq, slope,
			//                           fold, fmIndex). The baseline shifts
			//                           the grid mean, the spread scales each
			//                           filter's deviation from that mean.
			//   (3) Edge-gain baseline+spread :
			//                           one row per port (audio, fm). Same
			//                           math as filter linear params.
			//   (4) FM master         : on/off amount + on/off/crazy presets
			//                           + per-filter fmIndex re-roll.
			// Per-filter / per-edge values stay intact; the macros only
			// multiply or interpolate them.
			macroView = View();
			macroView.fixedHeight = macroCanvasH;
			macroView.background  = Color.gray(0.16);
			block({
				var lblStyle = { |s, big = false|
					StaticText().string_(s)
						.stringColor_(Color.gray(0.78))
						.font_(Font("Helvetica", if (big) { 12 } { 10 }, big))
				};
				var lfoTitleRow, lfoSubtitleRow, rateScaleRow, depthScaleRow;
				var shapeRow, speedRow, depthRow;
				var paramTitleRow, paramSubtitleRow;
				var freqRow, rqRow, slopeRow, foldRow, fmIndexParamRow;
				var edgeTitleRow, edgeSubtitleRow, audioEdgeRow, fmEdgeBSRow;
				var fmTitleRow, fmAmountRow, fmPresetRow;
				var orange   = Color.new255(180, 110,  60);
				var blue     = Color.new255( 70,  90, 120);
				var redish   = Color.new255(160,  60,  60);
				var green    = Color.new255( 60, 120,  80);

				// --- (1) LFO macros ---
				lfoTitleRow = HLayout(
					lblStyle.value("LFO macros", true),
					nil
				);

				lfoSubtitleRow = HLayout(
					lblStyle.value(
						"these controls drive ALL LFOs (filters + edge gains) "
						"at once. per-LFO values stay intact; the sliders "
						"multiply them. presets re-roll all LFOs."
					),
					nil
				);

				// Two continuous, broadcasting sliders. They write to both
				// the filter SynthDef and the \fbEdge SynthDef via
				// ~setAllLfo, which uses the shared lfoRateScale /
				// lfoDepthScale control name on both. Use the H-variant
				// so the reset button in the header can drive them
				// programmatically.
				rateScaleRow = ~uiSliderRowH.(
					"LFO rate scale (x)",
					ControlSpec(0.05, 20, \exp, 0, 1),
					1,
					{ |v| ~setAllLfo.(\lfoRateScale, v) }
				);
				depthScaleRow = ~uiSliderRowH.(
					"LFO depth scale (x)",
					ControlSpec(0, 2, \lin, 0, 1),
					1,
					{ |v| ~setAllLfo.(\lfoDepthScale, v) }
				);

				shapeRow = View();
				shapeRow.fixedHeight = 26;
				shapeRow.layout = HLayout(
					lblStyle.value("shape:").fixedWidth_(70),
					~uiPresetButton.("smooth",   { ~rerollLfoShapes.([0, 1, 4]) },          blue),
					~uiPresetButton.("periodic", { ~rerollLfoShapes.([0, 1, 2]) },          blue),
					~uiPresetButton.("pulses",   { ~rerollLfoShapes.([3, 3, 2]) },          orange),
					~uiPresetButton.("glitch",   { ~rerollLfoShapes.([3, 5, 5]) },          orange),
					~uiPresetButton.("random",   { ~rerollLfoShapes.([4, 5, 4, 5, 3]) },    orange),
					~uiPresetButton.("mixed",    { ~rerollLfoShapes.([0, 1, 2, 3, 4, 5]) }, blue),
					nil
				).spacing_(4).margins_(0);

				speedRow = View();
				speedRow.fixedHeight = 26;
				speedRow.layout = HLayout(
					lblStyle.value("speed:").fixedWidth_(70),
					~uiPresetButton.("slow",   { ~rerollLfoRates.(0.01, 0.2) }, blue),
					~uiPresetButton.("medium", { ~rerollLfoRates.(0.1, 1.0) },  blue),
					~uiPresetButton.("fast",   { ~rerollLfoRates.(0.5, 5.0) },  orange),
					~uiPresetButton.("mixed",  { ~rerollLfoRates.(0.02, 4.0) }, blue),
					nil
				).spacing_(4).margins_(0);

				depthRow = View();
				depthRow.fixedHeight = 26;
				depthRow.layout = HLayout(
					lblStyle.value("depths:").fixedWidth_(70),
					~uiPresetButton.("re-roll", { ~rerollLfoDepths.value }, green),
					~uiPresetButton.("zero",    { ~zeroLfoDepths.value },   redish),
					nil
				).spacing_(4).margins_(0);

				// --- (2) Filter / waveshaper baseline + spread ---
				// One compact row per param. Each row has TWO sliders:
				//   base   - shifts the grid mean for this param
				//            (multiplicative for log params: freq, rq;
				//             additive for linear params: slope, fold,
				//             fmIndex). Identity is 1 for log, 0 for lin.
				//   spread - scales each filter's deviation from the mean.
				//            0 = all filters collapse to (mean+baseline);
				//            1 = original per-filter values (no-op);
				//            >1 = filters pushed further apart.
				paramTitleRow = HLayout(
					lblStyle.value("Filter / waveshaper baseline + spread", true),
					nil
				);
				paramSubtitleRow = HLayout(
					lblStyle.value(
						"baseline shifts the grid mean for that param; spread "
						"scales each filter's deviation around it. set base "
						"to identity (1 for freq/rq, 0 for slope/fold/fmIdx) "
						"to disable. per-filter sliders stay intact."
					),
					nil
				);

				freqRow = ~uiBaselineSpreadRow.(
					"freq",
					ControlSpec(0.0625, 8, \exp, 0, 1), 1,
					{ |v| ~setAllFilters.(\freqBaseline, v) },
					ControlSpec(0, 3, \lin, 0, 1), 1,
					{ |v| ~setAllFilters.(\freqSpread,   v) }
				);
				rqRow = ~uiBaselineSpreadRow.(
					"rq",
					ControlSpec(0.1, 8, \exp, 0, 1), 1,
					{ |v| ~setAllFilters.(\rqBaseline, v) },
					ControlSpec(0, 3, \lin, 0, 1), 1,
					{ |v| ~setAllFilters.(\rqSpread,   v) }
				);
				slopeRow = ~uiBaselineSpreadRow.(
					"slope",
					ControlSpec(-3, 3, \lin, 0.01, 0), 0,
					{ |v| ~setAllFilters.(\slopeBaseline, v) },
					ControlSpec(0, 3, \lin, 0, 1), 1,
					{ |v| ~setAllFilters.(\slopeSpread,   v) }
				);
				foldRow = ~uiBaselineSpreadRow.(
					"fold",
					ControlSpec(-5, 5, \lin, 0.01, 0), 0,
					{ |v| ~setAllFilters.(\foldBaseline, v) },
					ControlSpec(0, 3, \lin, 0, 1), 1,
					{ |v| ~setAllFilters.(\foldSpread,   v) }
				);
				fmIndexParamRow = ~uiBaselineSpreadRow.(
					"fm idx",
					ControlSpec(-2000, 2000, \lin, 1, 0), 0,
					{ |v| ~setAllFilters.(\fmIndexBaseline, v) },
					ControlSpec(0, 3, \lin, 0, 1), 1,
					{ |v| ~setAllFilters.(\fmIndexSpread,   v) }
				);

				// --- (3) Edge-gain baseline + spread ---
				// Edge gain is signed [-3, 3] so the math is linear:
				//   gainEff = (gainMean + base) + (gain - gainMean) * spread
				// Audio and FM edges have separate means (snapshot at
				// ~makeGrid time) and separate macros so they can be
				// sculpted independently.
				edgeTitleRow = HLayout(
					lblStyle.value("Edge-gain baseline + spread", true),
					nil
				);
				edgeSubtitleRow = HLayout(
					lblStyle.value(
						"per-port baseline+spread on the edge gains. "
						"base=0 / spread=1 is the identity (no change); "
						"spread=0 collapses every edge to its port mean."
					),
					nil
				);

				audioEdgeRow = ~uiBaselineSpreadRow.(
					"audio",
					ControlSpec(-3, 3, \lin, 0.01, 0), 0,
					{ |v| ~setAllAudioEdges.(\gainBaseline, v) },
					ControlSpec(0, 3, \lin, 0, 1), 1,
					{ |v| ~setAllAudioEdges.(\gainSpread,   v) }
				);
				fmEdgeBSRow = ~uiBaselineSpreadRow.(
					"fm",
					ControlSpec(-3, 3, \lin, 0.01, 0), 0,
					{ |v| ~setAllFmEdges.(\gainBaseline, v) },
					ControlSpec(0, 3, \lin, 0, 1), 1,
					{ |v| ~setAllFmEdges.(\gainSpread,   v) }
				);

				// --- (4) FM master ---
				// Single global on/off + amount knob. Composes ON TOP of
				// the per-filter fmIndex baseline+spread above, so this
				// is the easiest way to mute / unmute FM globally.
				fmTitleRow = HLayout(
					lblStyle.value("FM master", true),
					nil
				);

				fmAmountRow = ~uiSliderRowH.(
					"FM amount (x, 0=off)",
					ControlSpec(0, 5, \lin, 0, 0),
					0,
					{ |v| ~setAllFilters.(\fmIndexScale, v) }
				);

				// IMPORTANT: bracket notation `fmAmountRow[\apply]` instead
				// of dot syntax `fmAmountRow.apply`. SC Event auto-applies
				// the stored value if it's a Function (calls it with the
				// Event as `self`/first arg) which would invoke the
				// slider's apply closure with the WHOLE EVENT as `val`,
				// producing nil from .clip and then "Message 'round' not
				// understood" from ControlSpec:unmap.
				fmPresetRow = View();
				fmPresetRow.fixedHeight = 26;
				fmPresetRow.layout = HLayout(
					lblStyle.value("FM:").fixedWidth_(70),
					~uiPresetButton.("off",      { fmAmountRow[\apply].value(0)   }, redish),
					~uiPresetButton.("subtle",   { fmAmountRow[\apply].value(0.3) }, blue),
					~uiPresetButton.("musical",  { fmAmountRow[\apply].value(1.0) }, blue),
					~uiPresetButton.("wild",     { fmAmountRow[\apply].value(2.5) }, orange),
					~uiPresetButton.("crazy",    { fmAmountRow[\apply].value(4.0) }, orange),
					~uiPresetButton.("re-roll",  { ~rerollFmIndex.(60, 400) },      green),
					nil
				).spacing_(4).margins_(0);

				// Wire the header reset button now that every row's
				// apply closure is in scope. Walking each row both
				// snaps the slider visually AND broadcasts the
				// identity value to the running synths via the row's
				// action closure.
				resetButton.action_({
					rateScaleRow[\apply].value(1);
					depthScaleRow[\apply].value(1);
					freqRow[\applyBase].value(1);
					freqRow[\applySpread].value(1);
					rqRow[\applyBase].value(1);
					rqRow[\applySpread].value(1);
					slopeRow[\applyBase].value(0);
					slopeRow[\applySpread].value(1);
					foldRow[\applyBase].value(0);
					foldRow[\applySpread].value(1);
					fmIndexParamRow[\applyBase].value(0);
					fmIndexParamRow[\applySpread].value(1);
					audioEdgeRow[\applyBase].value(0);
					audioEdgeRow[\applySpread].value(1);
					fmEdgeBSRow[\applyBase].value(0);
					fmEdgeBSRow[\applySpread].value(1);
					fmAmountRow[\apply].value(0);
				});

				macroView.layout = VLayout(
					lfoTitleRow,
					lfoSubtitleRow,
					rateScaleRow[\view],
					depthScaleRow[\view],
					shapeRow,
					speedRow,
					depthRow,
					paramTitleRow,
					paramSubtitleRow,
					freqRow[\view],
					rqRow[\view],
					slopeRow[\view],
					foldRow[\view],
					fmIndexParamRow[\view],
					edgeTitleRow,
					edgeSubtitleRow,
					audioEdgeRow[\view],
					fmEdgeBSRow[\view],
					fmTitleRow,
					fmAmountRow[\view],
					fmPresetRow,
					nil
				).spacing_(4).margins_(8);
			});

			// Macros live inside a ScrollView so the tall canvas stays
			// usable inside a fixed-size viewport. The hide toggle in
			// the header collapses this scroller.
			macroScroll = ScrollView();
			macroScroll.background = Color.gray(0.16);
			macroScroll.hasHorizontalScroller = false;
			macroScroll.autohidesScrollers   = false;
			macroScroll.fixedHeight = macroViewportH;
			macroView.minSize = Size(macroCanvasW, macroCanvasH);
			macroScroll.canvas = macroView;

			ctlView = View();
			ctlView.fixedHeight = ctlNaturalH;
			ctlView.layout = VLayout(*filters.collect({ |f|
				var id    = f[\id];
				// Capture the Synth reference ONCE, via bracket syntax. Dot
				// access like `~grid.nodes[id].synth` goes through Environment's
				// doesNotUnderstand and, depending on the stored value, can
				// dispatch to Event:set instead of Synth:set on the next call
				// in the chain -- triggering "Non Boolean in test" deep inside
				// Event. Capturing once also avoids per-tick lookups.
				var synth = ~grid[\nodes][id][\synth];
				var setKey = { |key| { |v| if (synth.notNil) { synth.set(key, v) } } };
				var row   = View();
				row.layout = HLayout(
					StaticText().string_(id.asString)
						.stringColor_(Color.white)
						.font_(Font("Helvetica", 14, true))
						.align_(\right).fixedWidth_(34),
					~uiSliderColumn.(
						"freq (Hz)",
						ControlSpec(40, 4000, \exp, 0, f[\freq] ? 440, "Hz"),
						f[\freq] ? 440,
						setKey.(\freq)
					),
					~uiSliderColumn.(
						"rq (= 1/Q)",
						ControlSpec(0.003, 1.0, \exp, 0, f[\rq] ? 0.1),
						f[\rq] ? 0.1,
						setKey.(\rq)
					),
					~uiSliderColumn.(
						"slope (cascade)",
						ControlSpec(1, 4, \lin, 0.01, f[\slope] ? 1),
						f[\slope] ? 1,
						setKey.(\slope)
					),
					~uiSliderColumn.(
						"fold (index)",
						ControlSpec(0, 5, \lin, 0.01, f[\fold] ? 0),
						f[\fold] ? 0,
						setKey.(\fold)
					),
					~uiSliderColumn.(
						"fm idx (Hz)",
						ControlSpec(0, 2000, \lin, 0, f[\fmIndex] ? 0),
						f[\fmIndex] ? 0,
						setKey.(\fmIndex)
					)
				).spacing_(8);
				row
			}));

			ctlScroll = ScrollView();
			ctlScroll.background = Color.gray(0.12);
			ctlScroll.hasHorizontalScroller = false;
			ctlScroll.autohidesScrollers   = false;
			ctlScroll.canvas = ctlView;

			win.layout = VLayout(headerView, topoScroll, macroScroll, ctlScroll)
				.margins_(10).spacing_(8);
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

// Auto-open ~0.3s after this file loads so the scene is already running.
{ 0.3.wait; ~showUI.value; nil }.fork(AppClock);

"--- 30-ui.scd: ~showUI / ~refreshUI / ~hideUI ready (auto-opening) ---".postln;
)
