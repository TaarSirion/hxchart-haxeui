package hxchart.haxeui.plot;

import hxchart.haxeui.trails.Pie;
import hxchart.haxeui.trails.Geo;
import hxchart.haxeui.trails.TrailRenderer;
import hxchart.haxeui.trails.Bar;
import hxchart.haxeui.trails.VoteBar;
import hxchart.core.coordinates.CoordinateSystem;
import haxe.ui.core.Component;
import haxe.ui.components.Label;
import haxe.ui.styles.StyleSheet;
import haxe.ui.styles.elements.Directive;
import haxe.ui.styles.elements.RuleElement;
import haxe.ui.containers.HBox;
import haxe.ui.containers.VBox;
import hxchart.core.chart.Invalidation;
import hxchart.core.chart.InvalidationFlag;
import haxe.ui.layouts.DefaultLayout;
import hxchart.haxeui.colors.ColorPalettes;
import hxchart.core.styling.ChartTheme;
import hxchart.haxeui.axis.Axis;
import hxchart.haxeui.trails.Scatter;
import haxe.ui.core.CompositeBuilder;
import hxchart.haxeui.legend.Legend;
import hxchart.haxeui.interaction.InteractionManager;
import haxe.ui.containers.Absolute;
import hxchart.core.trails.TrailInfo;
import hxchart.core.legend.LegendInfo;
import hxchart.core.tickinfo.NumericTickInfo;
import hxchart.core.tickinfo.DateTickInfo;
import hxchart.core.tickinfo.DomainEvent;
import hxchart.core.tickinfo.TickInfo;
import hxchart.core.spec.ChartSpec;
import hxchart.core.spec.LayoutSpec;
import hxchart.core.spec.NormalizedChart;
import hxchart.core.spec.SpecDiff;
import hxchart.core.spec.SpecTools;
import hxchart.core.events.EventBus;
import hxchart.core.events.ChartEvent;
import haxe.ui.events.MouseEvent;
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
 * stages. Layout or interaction changes fall back to a full rebuild.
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
	/** Group registry across all trails, in order of first appearance. */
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
	/** Typed chart events (hover, leave, click, zoom, legend toggle); one bus per chart. */
	public var eventBus:EventBus<Tx, Ty> = new EventBus<Tx, Ty>();
	/** Interaction behaviors requested through the spec. */
	public var interactions:Array<InteractionSpec> = [];
	/** Axis domains set through zoom/pan (axis id -> domain); survives updates. */
	public var zoomDomains:Map<String, {min:Float, max:Float}> = [];
	/** Group names toggled off through the legend. */
	public var hiddenGroups:Map<String, Bool> = [];
	/** Axis pair keys whose axis components need a rebuild (zoom/pan). */
	public var pendingPairRebuilds:Array<String> = [];
	/** Tick infos as normalized from the spec, before any zoom application. */
	var originalTickInfos:Map<String, TickInfo> = [];
	/** Tick margins as normalized from the spec (before auto-gutter growth). */
	var originalTickMargins:Map<String, Float> = [];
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
	 * derived from data ranges). Layout or interaction changes fall back to a full
	 * rebuild.
	 */
	public function update(spec:ChartSpec<Tx, Ty>):Void {
		if (!sameLayout(this.spec != null ? this.spec.layout : null, spec.layout)
			|| !sameInteractions(this.spec != null ? this.spec.interactions : null, spec.interactions)) {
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
		for (info in trailInfos) {
			for (axisInfo in info.axisInfo) {
				originalTickInfos.set(axisInfo.id, axisInfo.tickInfo);
				originalTickMargins.set(axisInfo.id, axisInfo.tickMargin);
			}
		}
		applyZoomDomains(DomainEvent.ZoomDomain);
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
		// Zoom state lives on the chart and survives spec updates.
		originalTickInfos = [];
		originalTickMargins = [];
		for (info in trailInfos) {
			for (axisInfo in info.axisInfo) {
				originalTickInfos.set(axisInfo.id, axisInfo.tickInfo);
				originalTickMargins.set(axisInfo.id, axisInfo.tickMargin);
			}
		}
		applyZoomDomains(DomainEvent.ZoomDomain);
		// The chart body must exist before the legend layout attaches it.
		chartBody = new Absolute();
		chartBody.percentWidth = 100;
		chartBody.percentHeight = 100;
		setLegend(normalized.layout != null ? normalized.layout.legend : null, normalized.layout);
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

	/**
	 * Interaction-relevant comparison: interactions configure the manager once,
	 * so a change forces a full rebuild.
	 */
	static function sameInteractions(a:Array<InteractionSpec>, b:Array<InteractionSpec>):Bool {
		if (a == null && b == null) {
			return true;
		}
		if (a == null) {
			a = [Tooltip];
		}
		if (b == null) {
			b = [Tooltip];
		}
		if (a.contains(Tooltip) != b.contains(Tooltip) || a.contains(LegendToggle) != b.contains(LegendToggle)) {
			return false;
		}
		final aZoom = zoomAxesOf(a);
		final bZoom = zoomAxesOf(b);
		if ((aZoom == null) != (bZoom == null)) {
			return false;
		}
		if (aZoom != null) {
			if (aZoom.length != bZoom.length) {
				return false;
			}
			for (id in aZoom) {
				if (!bZoom.contains(id)) {
					return false;
				}
			}
		}
		return true;
	}

	static function zoomAxesOf(interactions:Array<InteractionSpec>):Null<Array<String>> {
		for (interaction in interactions) {
			switch (interaction) {
				case Zoom(axes):
					return axes;
				case _:
			}
		}
		return null;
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
			return sameTitle(a.title, b.title) && sameTitle(a.subTitle, b.subTitle);
		}
		return la.useLegend == lb.useLegend && la.position == lb.position && sameTitle(la.title, lb.title)
			&& sameTitle(a.title, b.title) && sameTitle(a.subTitle, b.subTitle);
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

	private function setLegend(legendInfo:Null<LegendInfo>, ?layout:LayoutSpec, ?styleSheet:StyleSheet) {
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
					addChartContent(hbox, layout);
				case right:
					var hbox = new HBox();
					hbox.percentWidth = 100;
					hbox.percentHeight = 100;
					hbox.addComponent(chartBody);
					hbox.addComponent(legend);
					addChartContent(hbox, layout);
				case top:
					var vbox = new VBox();
					vbox.percentWidth = 100;
					vbox.percentHeight = 100;
					vbox.addComponent(legend);
					vbox.addComponent(chartBody);
					addChartContent(vbox, layout);
				case bottom:
					var vbox = new VBox();
					vbox.percentWidth = 100;
					vbox.percentHeight = 100;
					vbox.addComponent(chartBody);
					vbox.addComponent(legend);
					addChartContent(vbox, layout);
				case Point(x, y, vertical):
					chartBody.percentHeight = 100;
					chartBody.percentWidth = 100;
					legend.left = x;
					legend.top = y;
					addChartContent(chartBody, layout);
					addComponent(legend);
			}
		} else {
			addChartContent(chartBody, layout);
		}
	}

	/**
	 * Adds the chart's root content, wrapped below the chart title/subtitle
	 * when the layout declares one (title labels sit top-center above it).
	 */
	function addChartContent(content:Component, layout:Null<LayoutSpec>):Void {
		final title = layout != null ? layout.title : null;
		final subTitle = layout != null ? layout.subTitle : null;
		if ((title == null || title.text == null) && (subTitle == null || subTitle.text == null)) {
			addComponent(content);
			return;
		}
		final box = new VBox();
		box.percentWidth = 100;
		box.percentHeight = 100;
		if (title != null && title.text != null) {
			final label = new Label();
			label.text = title.text;
			label.addClass("chart-title");
			label.percentWidth = 100;
			label.styleSheet = chartTitleStyleSheet();
			box.addComponent(label);
		}
		if (subTitle != null && subTitle.text != null) {
			final label = new Label();
			label.text = subTitle.text;
			label.addClass("chart-subtitle");
			label.percentWidth = 100;
			label.styleSheet = chartTitleStyleSheet();
			box.addComponent(label);
		}
		box.addComponent(content);
		addComponent(box);
	}

	/** Default styles for the chart title labels (independent of user sheets). */
	static function chartTitleStyleSheet():StyleSheet {
		final sheet = new StyleSheet();
		sheet.addRule(new RuleElement(".chart-title", [
			new Directive("text-align", VString("center")),
			new Directive("font-size", VDimension(PX(20))),
			new Directive("color", VColor(ChartTheme.textColor))
		]));
		sheet.addRule(new RuleElement(".chart-subtitle", [
			new Directive("text-align", VString("center")),
			new Directive("font-size", VDimension(PX(15))),
			new Directive("color", VColor(ChartTheme.textColor))
		]));
		return sheet;
	}

	static function setLegendNodeDimmed(node:hxchart.haxeui.legend.LegendNode, dimmed:Bool, originalColor:Int):Void {
		// haxeui 1.7 components have no alpha; dim via the node colors. The
		// original color is passed in: LegendNode does not keep its `data`
		// around, so it cannot be read back from the node.
		final color = dimmed ? ChartTheme.dimmedColor : originalColor;
		node.symbolColor = color;
		node.textColor = color;
	}

	/**
	 * Applies the stored zoom domains to the trail axis infos: zoomed linear
	 * axes get a fresh tick info for their domain.
	 */
	function applyZoomDomains(event:DomainEvent):Void {
		for (info in trailInfos) {
			for (axisInfo in info.axisInfo) {
				final domain = zoomDomains.get(axisInfo.id);
				if (domain == null) {
					continue;
				}
				if (axisInfo.type == linear) {
					// The min/max tick path forces the range to start at zero,
					// which breaks zoomed domains; forDomain generates explicit
					// ticks covering the domain as-is. The event decides the
					// tick step: a pan keeps the step of the tick info being
					// panned, a zoom recomputes it from the new span.
					axisInfo.tickInfo = NumericTickInfo.forDomain(domain.min, domain.max, event,
						cast(axisInfo.tickInfo, NumericTickInfo));
				} else if (axisInfo.type == date) {
					// Date zoom/pan: regenerate a date tick list covering the
					// ms domain (a pan keeps the calendar step).
					axisInfo.tickInfo = DateTickInfo.forDomain(domain.min, domain.max, event,
						cast(axisInfo.tickInfo, DateTickInfo));
				}
			}
		}
	}

	/**
	 * The domain as normalized from the spec (before any zoom application):
	 * the floor for zoom-out and the bounds for pan clamping.
	 */
	public function originalDomainOf(axisId:String):Null<{min:Float, max:Float}> {
		final tickInfo = originalTickInfos.get(axisId);
		if (tickInfo != null && Std.isOfType(tickInfo, NumericTickInfo)) {
			final numeric = cast(tickInfo, NumericTickInfo);
			return {min: numeric.min, max: numeric.max};
		}
		if (tickInfo != null && Std.isOfType(tickInfo, DateTickInfo)) {
			final dateInfo = cast(tickInfo, DateTickInfo);
			if (dateInfo.min != null && dateInfo.max != null) {
				return {min: dateInfo.min.getTime(), max: dateInfo.max.getTime()};
			}
		}
		return null;
	}

	/**
	 * Sets the domain of one axis (zoom/pan) and schedules a rebuild of every
	 * axis pair that references it.
	 */
	public function setZoomDomain(axisId:String, min:Float, max:Float, ?event:DomainEvent = DomainEvent.ZoomDomain):Void {
		// A domain that lands exactly on the original one (the pan/zoom-out
		// clamp does this at the default zoom) must not store a zoom entry:
		// forDomain would regenerate the ticks with a different layout than
		// the original setAxisInfo-generated ones. Drop the entry instead, so
		// the axis keeps its original ticks and a clamped drag is a pure
		// no-op.
		final original = originalDomainOf(axisId);
		// The clamp arithmetic (origMax - span) carries ~1e-16 float jitter, so
		// a clamped pan back to the original domain must be recognized with a
		// relative tolerance - exact equality would store a zoom entry for a
		// pure no-op and regenerate the ticks from the jittered edges.
		if (original != null && Math.abs(min - original.min) <= (original.max - original.min) * 1e-9
			&& Math.abs(max - original.max) <= (original.max - original.min) * 1e-9) {
			if (zoomDomains.exists(axisId)) {
				zoomDomains.remove(axisId);
				applyZoomDomains(event);
				// The domain is back at the default, but the axis' tick info is
				// still the last zoomed domain's (applyZoomDomains only acts on
				// axes with entries left): restore the original tick info so
				// the default view keeps its original tick layout.
				restoreOriginalTickInfo(axisId);
				markPairRebuildsFor(axisId);
				invalidateComponentData();
			}
			return;
		}
		zoomDomains.set(axisId, {min: min, max: max});
		applyZoomDomains(event);
		markPairRebuildsFor(axisId);
		invalidateComponentData();
	}

	function markPairRebuildsFor(axisId:String):Void {
		for (info in trailInfos) {
			if (info.axisInfo[0].id != axisId && info.axisInfo[1].id != axisId) {
				continue;
			}
			final pairKey = '${info.axisInfo[0].id}|${info.axisInfo[1].id}';
			if (!pendingPairRebuilds.contains(pairKey)) {
				pendingPairRebuilds.push(pairKey);
			}
		}
	}

	/**
	 * Restores the original (normalized) tick info and tick margin of one axis
	 * across every trail that references it, so the default view keeps the
	 * creation-time layout (the auto-gutter's only-grow margin would otherwise
	 * keep any growth from the zoomed session).
	 */
	function restoreOriginalTickInfo(axisId:String):Void {
		final original = originalTickInfos.get(axisId);
		final originalMargin = originalTickMargins.get(axisId);
		if (original == null) {
			return;
		}
		for (info in trailInfos) {
			for (axisInfo in info.axisInfo) {
				if (axisInfo.id == axisId) {
					axisInfo.tickInfo = original;
					if (originalMargin != null) {
						axisInfo.tickMargin = originalMargin;
					}
				}
			}
		}
	}

	/** Restores the normalized domains and rebuilds the affected axis pairs. */
	public function resetZoom():Void {
		// A tick info can be stale while the zoom entry is already gone (the
		// setZoomDomain no-op drop did this before it restored the original):
		// rebuild whenever anything actually differs, not only on hadZoom. The
		// auto-grown tick margins are restored too, so the reset view always
		// matches the creation-time layout.
		var changed = false;
		for (info in trailInfos) {
			for (axisInfo in info.axisInfo) {
				final original = originalTickInfos.get(axisInfo.id);
				final originalMargin = originalTickMargins.get(axisInfo.id);
				if (original != null && (axisInfo.tickInfo != original || axisInfo.tickMargin != originalMargin)) {
					changed = true;
				}
				if (original != null) {
					axisInfo.tickInfo = original;
				}
				if (originalMargin != null) {
					axisInfo.tickMargin = originalMargin;
				}
			}
		}
		final hadZoom = zoomDomains.keys().hasNext();
		zoomDomains = [];
		if (hadZoom || changed) {
			for (info in trailInfos) {
				final pairKey = '${info.axisInfo[0].id}|${info.axisInfo[1].id}';
				if (!pendingPairRebuilds.contains(pairKey)) {
					pendingPairRebuilds.push(pairKey);
				}
			}
			invalidateComponentData();
		}
	}

	/**
	 * Toggles a group's visibility (legend interaction). Renderers consult
	 * `hiddenGroups` at render/pick time, so no record state changes.
	 */
	public function toggleGroup(group:String):Void {
		if (hiddenGroups.exists(group)) {
			hiddenGroups.remove(group);
		} else {
			hiddenGroups.set(group, true);
		}
		eventBus.dispatch(ChartEvent.LegendToggle(group));
		invalidation.mark(InvalidationFlag.Layout); // render-only broadcast
		invalidateComponentData();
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
		final legendToggle = interactions.contains(LegendToggle);
		for (i => group in groupOrder) {
			if (legend.childNodes.contains(group)) {
				continue;
			}
			final node = legend.addNode({
				style: {
					symbol: legendInfo.nodeStyle.symbol,
					symbolColor: palette[i]
				},
				text: group
			});
			if (legendToggle) {
				final nodeColor = palette[i];
				// Toggle targets invite clicking.
				node.customStyle.cursor = "pointer";
				setLegendNodeDimmed(node, hiddenGroups.exists(group), nodeColor);
				node.registerEvent(MouseEvent.MOUSE_UP, function(e) {
					toggleGroup(group);
					setLegendNodeDimmed(node, hiddenGroups.exists(group), nodeColor);
				});
			}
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
			if (interaction != null) {
				interaction.destroy();
			}
			interaction = new InteractionManager(_chart, _chart.eventBus, _chart.interactions);
			for (i in 0..._chart.trailInfos.length) {
				ensureTrail(i);
			}
			_chart.isAlive = true;
			chartFlags.clear();
			return;
		}

		// Zoom/pan domain changes: rebuild the affected axis pairs first.
		if (_chart.pendingPairRebuilds.length > 0) {
			final pending = _chart.pendingPairRebuilds;
			_chart.pendingPairRebuilds = [];
			for (pairKey in pending) {
				rebuildPair(pairKey);
			}
		}

		// Data dirt on axis-bound trails invalidates the derived axis ticks:
		// rebuild the affected axis pair and every renderer bound to it. Pies
		// and geo trails have no axis component of their own (see
		// `ensureTrail`) and refresh incrementally instead.
		final rebuildPairs:Array<String> = [];
		for (i => pending in _chart.trailInvalidations) {
			if (pending == null) {
				continue;
			}
			final info = _chart.trailInfos[i];
			if (!pending.data && !(info.type == voteBar && pending.style)) {
				continue;
			}
			switch (info.type) {
				case pie | geo:
					continue;
				case scatter | line | bar | voteBar:
					final pairKey = pairKeyFor(info);
					if (!rebuildPairs.contains(pairKey)) {
						rebuildPairs.push(pairKey);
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
			// its canvas was laid out (zero size) never redraws. Chart-level
			// axes dirt (auto-grown tick margins) re-positions every trail.
			final pending = _chart.trailInvalidations[i];
			final flags = pending != null ? pending.copy() : new Invalidation();
			if (chartFlags.layout) {
				flags.mark(InvalidationFlag.Layout);
			}
			if (chartFlags.axes) {
				flags.mark(InvalidationFlag.Axes);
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
		// The hover state follows the zoomed/rebuilt layout immediately.
		if (interaction != null) {
			interaction.refreshHover();
		}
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
			case geo:
				// Same for a geo trail: its axisInfo carries the longitude/
				// latitude value types, and the renderer fits the projected
				// geometry into its canvas instead of the axis plot rect. No
				// graticule is drawn yet.
			case _:
				final pairKey = pairKeyFor(info);
				getOrCreateAxis(pairKey, axisInfosForPair(pairKey));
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
		final renderer:TrailRenderer<Dynamic, Dynamic> = switch (info.type) {
			case scatter | line:
				new Scatter(info, _chart.axes.get(pairKey), _chart.chartBody, info.id, pairKey, _chart.coreCoordinateSystem, i);
			case bar:
				new Bar(info, _chart.axes.get(pairKey), _chart.chartBody, info.id, pairKey, _chart.coreCoordinateSystem);
			case voteBar:
				new VoteBar(info, _chart.axes.get(pairKey), _chart.chartBody, info.id, pairKey, _chart.coreCoordinateSystem);
			case pie:
				new Pie(info, _chart.chartBody, info.id, _chart.coreCoordinateSystem);
			case geo:
				// The geo calculation gets a coordinate system of its own: its
				// projected points live in the projection's space, not in the
				// chart's core space (see the renderer).
				new Geo(info, _chart.chartBody, info.id, new CoordinateSystem());
		};
		renderer.hiddenGroups = _chart.hiddenGroups;
		return renderer;
	}

	/**
	 * The axis infos an axis component is built from: the trail's plot pair
	 * plus its value axis, when it has one. Zoom, rebuilds and pruning stay
	 * keyed on the pair itself, so the value axis travels with it.
	 */
	function axisInfosForPair(pairKey:String):Null<Array<hxchart.core.axis.AxisInfo>> {
		var plot:Array<hxchart.core.axis.AxisInfo> = null;
		var value:hxchart.core.axis.AxisInfo = null;
		for (info in _chart.trailInfos) {
			if (pairKeyFor(info) != pairKey) {
				continue;
			}
			if (plot == null) {
				plot = info.axisInfo;
			}
			if (value == null && info.valueAxisInfo != null) {
				value = info.valueAxisInfo;
			}
		}
		if (plot == null) {
			return null;
		}
		final infos = plot.copy();
		if (value != null) {
			infos.push(value);
		}
		return infos;
	}

	/**
	 * Rebuilds an axis pair from the (new) axis info and recreates every
	 * renderer bound to it, since their calculations captured the old ticks.
	 */
	function rebuildPair(pairKey:String):Void {
		final axisInfo = axisInfosForPair(pairKey);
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
		// Axes stay at the bottom of the body's child order, so their
		// gridlines and axis line sit under the trail canvases after every
		// rebuild (a plain addComponent would paint them over the data).
		_chart.chartBody.addComponentAt(axis, 0);
		wireAxisGeometry(axis);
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
		// Bottom of the child order: gridlines and the axis line stay under
		// the trail canvases (see rebuildPair).
		_chart.chartBody.addComponentAt(axis, 0);
		wireAxisGeometry(axis);
	}

	/** Auto-grown tick margins move the ticks: trails must re-position. */
	function wireAxisGeometry(axis:Axis):Void {
		axis.onGeometryChanged = () -> {
			// The tick margin change moves ticks and the plot rect in core
			// space: trails must re-run positionData (the Axes flag), not just
			// re-render — a render-only pass would draw the polylines from the
			// stale coordinates and clip them at the new plot rect.
			_chart.invalidation.mark(InvalidationFlag.Axes);
			_chart.invalidateComponentData();
		};
	}
}