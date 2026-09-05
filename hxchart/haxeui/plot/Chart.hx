package hxchart.haxeui.plot;

import hxchart.haxeui.trails.Pie;
import hxchart.haxeui.trails.TrailRenderer;
import hxchart.haxeui.trails.Bar;
import hxchart.core.coordinates.CoordinateSystem;
import haxe.ui.core.Component;
import haxe.ui.styles.StyleSheet;
import haxe.ui.containers.HBox;
import haxe.ui.containers.VBox;
import hxchart.core.events.EventLayer.EventHandler;
import haxe.ui.events.MouseEvent;
import haxe.ui.layouts.DefaultLayout;
import hxchart.haxeui.colors.ColorPalettes;
import haxe.ui.behaviours.Behaviour;
import hxchart.haxeui.axis.Axis;
import hxchart.haxeui.trails.Scatter;
import haxe.ui.core.CompositeBuilder;
import hxchart.haxeui.legend.Legend;
import haxe.ui.containers.Absolute;
import hxchart.core.chart.ChartStatus;
import hxchart.core.trails.TrailInfo;
import hxchart.core.legend.LegendInfo;
import hxchart.core.spec.ChartSpec;
import hxchart.core.spec.NormalizedChart;
import hxchart.core.spec.SpecTools;

/**
 * Object for visualising one or multiple plots.
 *
 * A plot consists of one or multiple trails. A trail can be something like a
 * scatter-plot, line-chart, bar-chart etc.
 *
 * A chart is defined declaratively through a `ChartSpec`: all defaults (axes,
 * styling, groups, palette) are filled by `SpecTools.normalize`. The spec is
 * the only input — `update(spec)` replaces the chart contents (Phase 1 rebuilds
 * fully; later phases diff specs into granular updates).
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
	 * Phase 1 rebuilds everything from the spec (correct, not yet incremental).
	 */
	public function update(spec:ChartSpec<Tx, Ty>):Void {
		removeAllComponents();
		trails = [];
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
		// The chart body must exist before the legend layout attaches it.
		chartBody = new Absolute();
		chartBody.percentWidth = 100;
		chartBody.percentHeight = 100;
		setLegend(normalized.layout != null ? normalized.layout.legend : null);
		buildLegendNodes();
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
	var eventHandler:EventHandler;

	public function new(chart:Chart<Dynamic, Dynamic>) {
		super(chart);
		_chart = chart;
		_chart.styleSheet = chart.chartStyleSheet;
		eventHandler = {};
		_chart.registerEvent(MouseEvent.MOUSE_MOVE, function(e) {
			for (handler in eventHandler.hoverHandlers) {
				handler(e);
			}
		});
		// _chart.registerEvent(MouseEvent.CLICK, function(e) {
		// 	for (handler in eventHandler.clickHandlers) {
		// 		handler(e);
		// 	}
		// });
	}

	override function destroy() {
		_chart.unregisterEvents(MouseEvent.MOUSE_MOVE);
		super.destroy();
	}

	override function validateComponentData() {
		super.validateComponentData();
		if (_chart.isAlive) {
			validateCharts(ChartStatus.redraw);
			return;
		}
		validateCharts(ChartStatus.start);
		_chart.isAlive = true;
	}

	override function validateComponentLayout():Bool {
		validateCharts(ChartStatus.redraw);
		return super.validateComponentLayout();
	}

	function validateCharts(status:ChartStatus) {
		if (status == ChartStatus.start) {
			_chart.axes = new Map();
			eventHandler = {};
		}
		for (i => chartInfo in _chart.trailInfos) {
			if (chartInfo == null) {
				continue;
			}
			// Axes (types, ticks, sharing) are resolved by SpecTools.normalize;
			// here we only build one Axis component per referenced axis pair.
			final pairKey = '${chartInfo.axisInfo[0].id}|${chartInfo.axisInfo[1].id}';
			switch (chartInfo.type) {
				case scatter | line:
					getOrCreateAxis(pairKey, chartInfo.axisInfo);
					var scatter:Scatter<Dynamic, Dynamic> = null;
					if (_chart.trails.length < (i + 1)) {
						scatter = new Scatter(chartInfo, _chart.axes.get(pairKey), _chart.chartBody, chartInfo.id, pairKey, eventHandler,
							_chart.coreCoordinateSystem, i);
						_chart.trails.push(scatter);
					} else {
						scatter = cast _chart.trails[i];
					}
					scatter.validateChart(status);
				case bar:
					getOrCreateAxis(pairKey, chartInfo.axisInfo);
					var bar:Bar<Dynamic, Dynamic> = null;
					if (_chart.trails.length < (i + 1)) {
						bar = new Bar(chartInfo, _chart.axes.get(pairKey), _chart.chartBody, chartInfo.id, pairKey, _chart.coreCoordinateSystem);
						_chart.trails.push(bar);
					} else {
						bar = cast _chart.trails[i];
					}
					bar.validateChart(status);
				case pie:
					// A pie needs no axis component; its axisInfo only carries
					// the value-axis types for the core calculation.
					var pie:Pie<Dynamic, Dynamic> = null;
					if (_chart.trails.length < (i + 1)) {
						pie = new Pie(chartInfo, _chart.chartBody, chartInfo.id, _chart.coreCoordinateSystem);
						_chart.trails.push(pie);
					} else {
						pie = cast _chart.trails[i];
					}
					pie.validateChart(status);
			}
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