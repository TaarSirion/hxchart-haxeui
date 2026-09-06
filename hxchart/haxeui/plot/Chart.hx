package hxchart.haxeui.plot;

import hxchart.haxeui.trails.Pie;
import hxchart.haxeui.trails.TrailRenderer;
import hxchart.haxeui.trails.Bar;
import hxchart.core.coordinates.CoordinateSystem;
import haxe.ui.core.Component;
import haxe.ui.styles.StyleSheet;
import haxe.ui.containers.HBox;
import haxe.ui.containers.VBox;
import hxchart.core.chart.Invalidation;
import hxchart.core.chart.InvalidationFlag;
import haxe.ui.layouts.DefaultLayout;
import hxchart.haxeui.colors.ColorPalettes;
import hxchart.haxeui.axis.Axis;
import hxchart.haxeui.trails.Scatter;
import haxe.ui.core.CompositeBuilder;
import hxchart.haxeui.legend.Legend;
import hxchart.haxeui.interaction.InteractionManager;
import haxe.ui.containers.Absolute;
import hxchart.core.trails.TrailInfo;
import hxchart.core.legend.LegendInfo;
import hxchart.core.spec.ChartSpec;
import hxchart.core.spec.LayoutSpec;
import hxchart.core.spec.NormalizedChart;
import hxchart.core.spec.SpecDiff;
import hxchart.core.spec.SpecTools;
import hxchart.core.events.EventBus;
import hxchart.core.spec.InteractionSpec;

/**
 * Object for visualising one or multiple plots.
 *
 * A plot consists of one or multiple trails. A trail can be something like a
 * scatter-plot, line-chart, bar-chart etc.
 *
 * A chart is defined declaratively through a `ChartSpec`; all defaults (axes,
 * styling, groups, palette) are filled by `SpecTools.normalize`. The spec is
 * the only input: `update(spec)` diffs the new spec against the current one
 * (coarse, reference-based — see `SpecDiff`) and marks exactly the invalidation
 * layers that changed, so the next update pass re-runs only the affected
 * stages. Layout changes fall back to a full rebuild.
 *
 * Beware that trails in the same plot share the same underlying coordinates
 * (i.e. axes, or something similar) and styling. This may have unintended
 * consequences, when the types don't mix well.
 */ @:composite(Builder)
class Chart<Tx, Ty> extends Component {
	public var spec:Null<ChartSpec<Tx, Ty>>;
	public var trailInfos:Array<TrailInfo<Tx, Ty>>;
	public var trails:Array<TrailRenderer<Dynamic, Dynamic>>;
	public var legendInfo:LegendInfo;

	public var chartBody:Absolute;
	/** Group registry across all traces, in order of first appearance. */
	public var groups:Map<String, Int>;
	/** Group names ordered by registry index, aligned with `palette`. */
	public var groupOrder:Array<String>;
	/** Chart-wide palette (user palettes + defaults), aligned with `groups`. */
	public var palette:Array<Int>;
	public var axes:Map<String, Axis>;
	public var legend:Legend;
	public var chartStyleSheet:StyleSheet;

	/** Chart-level invalidation flags, consumed by the update pass. */
	public var invalidation:Invalidation = new Invalidation();
	/** Typed event dispatch for interaction events (hover/click/...). */
	public var eventBus:EventBus<Tx, Ty> = new EventBus<Tx, Ty>();
	/** Interaction behaviors requested through the spec. */
	public var interactions:Array<InteractionSpec> = [];
	/** Per-trail pending invalidation flags, aligned with `trails`. */
	public var trailInvalidations:Array<Null<Invalidation>> = [];

	public var coreCoordinateSystem:CoordinateSystem;

	public var isAlive:Bool = false;

	public function new(spec:ChartSpec<Tx, Ty>, ?styleSheet:StyleSheet) {
		super();
		coreCoordinateSystem = new CoordinateSystem();
		trails = [];
		axes = new Map();
		chartStyleSheet = styleSheet;
		applySpec(spec);
	}

	/**
	 * Replaces the chart definition with a new spec.
	 *
	 * The new spec is diffed against the current one (`SpecDiff`): unchanged
	 * trails are skipped entirely, style changes re-run data + render, data
	 * changes rebuild the affected axis pair and its renderers (axis ticks are
	 * derived from data ranges). Layout changes fall back to a full rebuild.
	 */
	public function update(spec:ChartSpec<Tx, Ty>):Void {
		if (!sameLayout(this.spec != null ? this.spec.layout : null, spec.layout)) {
			fullRebuild(spec);
			return;
		}
		final normalized = SpecTools.normalize(spec, ColorPalettes.defaultColors);
		final oldTrails = trails;
		final oldNormalized:NormalizedChart<Tx, Ty> = {
			trails: trailInfos,
			groups: groups,
			groupNames: groupOrder,
			palette: palette,
			layout: null,
			interactions: []
		};
		final diff = SpecDiff.diff(oldNormalized, normalized);

		for (oldIndex in diff.removed) {
			final renderer = oldTrails[oldIndex];
			if (renderer != null) {
				removeTrailComponents(renderer);
			}
		}

		final newRenderers:Array<TrailRenderer<Dynamic, Dynamic>> = [];
		final newTrailInvalidations:Array<Null<Invalidation>> = [];
		for (i => flags in diff.trailFlags) {
			if (flags == null) {
				newRenderers.push(null);
				newTrailInvalidations.push(null);
				continue;
			}
			final renderer = oldTrails[i];
			renderer.setTrailInfo(normalized.trails[i]);
			newRenderers.push(renderer);
			newTrailInvalidations.push(flags);
		}

		this.spec = spec;
		trails = newRenderers;
		trailInvalidations = newTrailInvalidations;
		trailInfos = normalized.trails;
		groups = normalized.groups;
		groupOrder = normalized.groupNames;
		palette = normalized.palette;
		interactions = normalized.interactions;
		if (diff.legend) {
			invalidation.mark(InvalidationFlag.Legend);
		}
		invalidateComponentData();
	}

	/** Full rebuild: tears the chart down and re-applies the spec. */
	function fullRebuild(spec:ChartSpec<Tx, Ty>):Void {
		removeAllComponents();
		trails = [];
		trailInvalidations = [];
		axes = new Map();
		isAlive = false;
		applySpec(spec);
		invalidateComponentData();
	}

	function applySpec(spec:ChartSpec<Tx, Ty>):Void {
		this.spec = spec;
		final normalized = SpecTools.normalize(spec, ColorPalettes.defaultColors);
		trailInfos = normalized.trails;
		groups = normalized.groups;
		groupOrder = normalized.groupNames;
		palette = normalized.palette;
		interactions = normalized.interactions;
		trailInvalidations = [for (info in normalized.trails) null];
		// The chart body must exist before the legend layout attaches it.
		chartBody = new Absolute();
		chartBody.percentWidth = 100;
		chartBody.percentHeight = 100;
		setLegend(normalized.layout != null ? normalized.layout.legend : null);
		buildLegendNodes();
	}

	/**
	 * Removes the trail's canvas (and hover layer) from the chart body.
	 */
	public function removeTrailComponents(renderer:TrailRenderer<Dynamic, Dynamic>):Void {
		final ids = [renderer.id, renderer.id + "_hover"];
		for (id in ids) {
			final comp = chartBody.findComponent(id);
			if (comp != null) {
				chartBody.removeComponent(comp);
			}
		}
	}

	/**
	 * Rebuilds the legend entries from the current group order and palette.
	 */
	public function rebuildLegend():Void {
		if (legend == null || !legendInfo.useLegend) {
			return;
		}
		legend.removeAllComponents();
		legend.childNodes = [];
		buildLegendNodes();
	}

	static function sameLayout(a:Null<LayoutSpec>, b:Null<LayoutSpec>):Bool {
		if (a == null && b == null) {
			return true;
		}
		if (a == null || b == null) {
			return false;
		}
		final la = a.legend;
		final lb = b.legend;
		if ((la == null) != (lb == null)) {
			return false;
		}
		if (la == null) {
			return true;
		}
		return la.useLegend == lb.useLegend && la.position == lb.position && sameTitle(la.title, lb.title);
	}

	static function sameTitle(a:Null<{text:String}>, b:Null<{text:String}>):Bool {
		if (a == null && b == null) {
			return true;
		}
		if (a == null || b == null) {
			return false;
		}
		return a.text == b.text;
	}

	private function setLegend(legendInfo:Null<LegendInfo>, ?styleSheet:StyleSheet) {
		if (legendInfo == null) {
			legendInfo = {
				useLegend: false
			};
		}
		this.legendInfo = legendInfo;
		if (legendInfo.useLegend) {
			this.legend = new Legend(legendInfo, styleSheet);

			switch (legend.legendPosition) {
				case left:
					var hbox = new HBox();
					hbox.percentWidth = 100;
					hbox.percentHeight = 100;
					hbox.addComponent(legend);
					hbox.addComponent(chartBody);
					addComponent(hbox);
				case right:
					var hbox = new HBox();
					hbox.percentWidth = 100;
					hbox.percentHeight = 100;
					hbox.addComponent(chartBody);
					hbox.addComponent(legend);
					addComponent(hbox);
				case top:
					var vbox = new VBox();
					vbox.percentWidth = 100;
					vbox.percentHeight = 100;
					vbox.addComponent(legend);
					vbox.addComponent(chartBody);
					addComponent(vbox);
				case bottom:
					var vbox = new VBox();
					vbox.percentWidth = 100;
					vbox.percentHeight = 100;
					vbox.addComponent(chartBody);
					vbox.addComponent(legend);
					addComponent(vbox);
				case Point(x, y, vertical):
					chartBody.percentHeight = 100;
					chartBody.percentWidth = 100;
					legend.left = x;
					legend.top = y;
					addComponent(chartBody);
					addComponent(legend);
			}
		} else {
			addComponent(chartBody);
		}
	}

	function buildLegendNodes():Void {
		if (!legendInfo.useLegend) {
			return;
		}
		legendInfo.validate();
		if (legendInfo.data != null) {
			for (node in legendInfo.data) {
				legend.addNode(node);
			}
			return;
		}
		// Iterate the ordered group list — Map iteration order is not
		// guaranteed to match registry indices, and the palette is index-based.
		for (i => group in groupOrder) {
			if (legend.childNodes.contains(group)) {
				continue;
			}
			legend.addNode({
				style: {
					symbol: legendInfo.nodeStyle.symbol,
					symbolColor: palette[i]
				},
				text: group
			});
		}
	}
}

@:dox(hide) @:noCompletion
class ChartLayout extends DefaultLayout {}

class Builder extends CompositeBuilder {
	var _chart:Chart<Dynamic, Dynamic>;
	var interaction:InteractionManager;

	public function new(chart:Chart<Dynamic, Dynamic>) {
		super(chart);
		_chart = chart;
		_chart.styleSheet = chart.chartStyleSheet;
	}

	override function destroy() {
		if (interaction != null) {
			interaction.destroy();
			interaction = null;
		}
		super.destroy();
	}

	override function validateComponentData() {
		super.validateComponentData();
		runCharts();
	}

	override function validateComponentLayout():Bool {
		// Canvas size changes only need a re-render; mark the layer and let the
		// pass consume it (coalesced with everything else pending).
		_chart.invalidation.mark(InvalidationFlag.Layout);
		runCharts();
		return super.validateComponentLayout();
	}

	/**
	 * The single update pass. Flag-gated: without pending flags it is a no-op,
	 * so multiple invalidations between frames collapse into one run.
	 */
	function runCharts():Void {
		final chartFlags = _chart.invalidation;
		if (!_chart.isAlive) {
			if (interaction == null) {
				interaction = new InteractionManager(_chart, _chart.eventBus, hasTooltip());
			}
			for (i in 0..._chart.trailInfos.length) {
				ensureTrail(i);
			}
			_chart.isAlive = true;
			chartFlags.clear();
			return;
		}

		// Data dirt on axis-bound trails invalidates the derived axis ticks:
		// rebuild the affected axis pair and every renderer bound to it. Pies
		// have no axes and refresh incrementally instead.
		final rebuildPairs:Array<String> = [];
		for (i => pending in _chart.trailInvalidations) {
			if (pending != null && pending.data) {
				switch (_chart.trailInfos[i].type) {
					case pie:
						continue;
					case _:
						final pairKey = pairKeyFor(_chart.trailInfos[i]);
						if (!rebuildPairs.contains(pairKey)) {
							rebuildPairs.push(pairKey);
						}
				}
			}
		}
		for (pairKey in rebuildPairs) {
			rebuildPair(pairKey);
		}

		// Refresh trails whose flags are set; skip untouched ones entirely.
		for (i => info in _chart.trailInfos) {
			final renderer = _chart.trails[i];
			if (renderer == null) {
				ensureTrail(i);
				continue;
			}
			// Chart-level layout dirt applies to every trail, even one without
			// pending marks of its own — otherwise a trail that rendered before
			// its canvas was laid out (zero size) never redraws.
			final pending = _chart.trailInvalidations[i];
			final flags = pending != null ? pending.copy() : new Invalidation();
			if (chartFlags.layout) {
				flags.mark(InvalidationFlag.Layout);
			}
			if (flags.any()) {
				renderer.refresh(flags);
			}
			_chart.trailInvalidations[i] = null;
		}

		if (chartFlags.legend) {
			_chart.rebuildLegend();
		}

		pruneAxes();
		chartFlags.clear();
	}

	function hasTooltip():Bool {
		return _chart.interactions != null && _chart.interactions.contains(Tooltip);
	}

	function pairKeyFor(info:TrailInfo<Dynamic, Dynamic>):String {
		return '${info.axisInfo[0].id}|${info.axisInfo[1].id}';
	}

	/** Makes sure a renderer exists for the trail at `i` (data+position run in its constructor). */
	function ensureTrail(i:Int):Void {
		final info = _chart.trailInfos[i];
		switch (info.type) {
			case pie:
				// A pie needs no axis component; its axisInfo only carries the
				// value-axis types for the core calculation.
			case _:
				getOrCreateAxis(pairKeyFor(info), info.axisInfo);
		}
		if (_chart.trails[i] == null) {
			final renderer = createTrail(i);
			_chart.trails[i] = renderer;
			// The constructor already ran data + positioning; only render.
			final renderOnly = new Invalidation();
			renderOnly.mark(InvalidationFlag.Layout);
			renderer.refresh(renderOnly);
		}
	}

	function createTrail(i:Int):TrailRenderer<Dynamic, Dynamic> {
		final info = _chart.trailInfos[i];
		final pairKey = pairKeyFor(info);
		switch (info.type) {
			case scatter | line:
				return new Scatter(info, _chart.axes.get(pairKey), _chart.chartBody, info.id, pairKey, _chart.coreCoordinateSystem, i);
			case bar:
				return new Bar(info, _chart.axes.get(pairKey), _chart.chartBody, info.id, pairKey, _chart.coreCoordinateSystem);
			case pie:
				return new Pie(info, _chart.chartBody, info.id, _chart.coreCoordinateSystem);
		}
	}

	/**
	 * Rebuilds an axis pair from the (new) axis info and recreates every
	 * renderer bound to it, since their calculations captured the old ticks.
	 */
	function rebuildPair(pairKey:String):Void {
		var axisInfo:Array<hxchart.core.axis.AxisInfo> = null;
		for (info in _chart.trailInfos) {
			if (pairKeyFor(info) == pairKey) {
				axisInfo = info.axisInfo;
				break;
			}
		}
		if (axisInfo == null) {
			return;
		}
		final oldAxis = _chart.axes.get(pairKey);
		if (oldAxis != null) {
			_chart.chartBody.removeComponent(oldAxis);
		}
		final axis = new Axis(pairKey, axisInfo, new CoordinateSystem());
		axis.percentHeight = 100;
		axis.percentWidth = 100;
		_chart.axes.set(pairKey, axis);
		_chart.chartBody.addComponent(axis);
		for (i => info in _chart.trailInfos) {
			if (pairKeyFor(info) != pairKey) {
				continue;
			}
			final renderer = _chart.trails[i];
			if (renderer != null) {
				removeTrailComponents(renderer);
			}
			_chart.trails[i] = createTrail(i);
			final renderOnly = new Invalidation();
			renderOnly.mark(InvalidationFlag.Layout);
			_chart.trails[i].refresh(renderOnly);
			_chart.trailInvalidations[i] = null;
		}
	}

	function removeTrailComponents(renderer:TrailRenderer<Dynamic, Dynamic>):Void {
		final ids = [renderer.id, renderer.id + "_hover"];
		for (id in ids) {
			final comp = _chart.chartBody.findComponent(id);
			if (comp != null) {
				_chart.chartBody.removeComponent(comp);
			}
		}
	}

	/** Drops axis components that no trail references anymore. */
	function pruneAxes():Void {
		final referenced = new Map<String, Bool>();
		for (info in _chart.trailInfos) {
			referenced.set(pairKeyFor(info), true);
		}
		final drop:Array<String> = [];
		for (key => _ in _chart.axes) {
			if (!referenced.exists(key)) {
				drop.push(key);
			}
		}
		for (key in drop) {
			final axis = _chart.axes.get(key);
			if (axis != null) {
				_chart.chartBody.removeComponent(axis);
			}
			_chart.axes.remove(key);
		}
	}

	function getOrCreateAxis(pairKey:String, axisInfo:Array<hxchart.core.axis.AxisInfo>):Void {
		if (_chart.axes.exists(pairKey)) {
			return;
		}
		var axis = new Axis(pairKey, axisInfo, new CoordinateSystem());
		axis.percentHeight = 100;
		axis.percentWidth = 100;
		_chart.axes.set(pairKey, axis);
		_chart.chartBody.addComponent(axis);
	}
}