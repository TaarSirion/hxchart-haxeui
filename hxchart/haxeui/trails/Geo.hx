package hxchart.haxeui.trails;

import haxe.ui.components.Canvas;
import haxe.ui.containers.Absolute;
import hxchart.core.trails.TrailInfo;
import hxchart.core.coordinates.CoordinateSystem;
import hxchart.core.trails.Geo in GeoCalc;
import hxchart.core.trails.Geo.GeoData;
import hxchart.core.chart.Invalidation;
import hxchart.core.chart.InvalidationTools;
import hxchart.core.interaction.PickResult;
import hxchart.core.events.EventLayer.EventObject;
import hxchart.core.styling.StyleValue;
import hxchart.core.styling.TrailStyle;
import hxchart.core.styling.TrailStyle.TrailStyleTools;
import hxchart.core.utils.Point;

/**
 * Renderer for `geo` trails: draws the projected geometry of the core geo
 * calculation (`hxchart.core.trails.Geo`) on its own canvas.
 *
 * Geometry placement: the projected points live in the projection's own
 * coordinate space (Equal Earth output units, y pointing north), which is
 * unrelated to the lon/lat axis space the chart's axes are built from. The
 * renderer therefore does not use the axis plot rect: it fits the projected
 * points into its canvas with a single uniform scale, so the drawn shape
 * reflects the projection as it currently computes (a per-axis fit would
 * stretch the map to the canvas aspect ratio and hide that). Consequences
 * that are not wired yet:
 *  - no axis component is built for a geo trail (see `Chart.Builder`), so no
 *    graticule/labels are drawn and the lon/lat axes are used for value types
 *    only;
 *  - the fit is per trail, so two geo trails in one chart would each fit their
 *    own extent instead of sharing a map frame;
 *  - `pick` returns nothing: the core record keeps the projected coordinates
 *    and the radian values only, so there is no value to report in a tooltip
 *    (see `pick`);
 *  - points the projection returns as non-finite (NaN) are skipped while
 *    drawing, the same way an off-plot point is skipped elsewhere.
 *
 * Drawing follows the house style of the other renderers: `positionOption:
 * filled` closes the path and fills it with `fillAlpha` (a map/area), the
 * default draws the open polylines (routes) with the stroke width taken from
 * `style.size`, like the line trail does. Groups are drawn as separate
 * subpaths of one path - that is what keeps rings apart (no line from the end
 * of one state to the start of the next) and what lets the non-zero winding
 * rule punch polygon holes.
 *
 * On the html5 backend the path is written as one SVG `<path>` element with a
 * single `d` attribute. haxeui's `SVGPathBuilder` re-serializes and re-writes
 * the whole attribute on every vertex, which costs O(n²) and made a real
 * outline (Germany's 16 states, ~14.5k vertices) take minutes to paint; one
 * write per render paints the same geometry in milliseconds. Other backends
 * keep the portable `componentGraphics` path below.
 */
private typedef Fit = {
	scale:Float,
	centerX:Float,
	centerY:Float,
	midX:Float,
	midY:Float
}

/** Where the path walk sends its vertices (graphics API or SVG serialization). */
private typedef PathSink = {
	var moveTo:Float->Float->Void;
	var lineTo:Float->Float->Void;
}

class Geo<Tx, Ty> implements TrailRenderer<Tx, Ty> {
	public var id:String;

	public var parent:Absolute;
	public var dataCanvas:Canvas;

	/** Alias of `trailInfo`, matching the other renderers. */
	public var chartInfo:TrailInfo<Tx, Ty>;

	public var trailInfo:TrailInfo<Tx, Ty>;

	/** Group names toggled off (legend); their subpaths are skipped. */
	public var hiddenGroups:Map<String, Bool>;

	public var geoCalc:GeoCalc<Tx, Ty>;

	/** Fraction of the canvas kept free around the fitted geometry. */
	public static inline final PADDING:Float = 0.08;

	#if haxeui_html5
	static inline final SVG_NS:String = "http://www.w3.org/2000/svg";
	#end

	public function new(trailInfo:TrailInfo<Tx, Ty>, parent:Absolute, id:String, coordSystem:CoordinateSystem) {
		geoCalc = new GeoCalc(trailInfo, coordSystem);
		geoCalc.validateChart();

		this.parent = parent;
		dataCanvas = new Canvas();
		dataCanvas.id = id;
		dataCanvas.percentHeight = 100;
		dataCanvas.percentWidth = 100;
		this.id = id;
		this.chartInfo = trailInfo;
		this.trailInfo = trailInfo;
	}

	public function setTrailInfo(info:TrailInfo<Tx, Ty>):Void {
		chartInfo = info;
		trailInfo = info;
	}

	/** Re-runs the pipeline stages requested by the flags. */
	public function refresh(flags:Invalidation):Void {
		var canvasComponent = parent.findComponent(id, Canvas);
		if (canvasComponent != null) {
			dataCanvas = canvasComponent;
		}
		if (InvalidationTools.needsData(flags)) {
			geoCalc.setData(trailInfo.data, trailInfo.style);
		}
		if (InvalidationTools.needsPosition(flags)) {
			geoCalc.positionData(trailInfo.style);
		}
		if (InvalidationTools.needsRender(flags)) {
			render(trailInfo.style);
		}
	}

	public function render(style:TrailStyle):Void {
		if (parent.findComponent(id, Canvas) == null) {
			parent.addComponent(dataCanvas);
		}
		// Clearing through the graphics impl also wipes any path element this
		// renderer appended in an earlier pass.
		final g = dataCanvas.componentGraphics;
		g.clear();
		if (parent.width <= 0 || parent.height <= 0) {
			// Not laid out yet: the chart marks the layout flag again once
			// the canvas has a size, which re-runs this render.
			return;
		}
		final fit = fitOf(geoCalc.dataByGroup);
		if (fit == null) {
			return;
		}

		final filled = style != null && style.positionOption == filled;
		final color = strokeColor(style);
		final alpha = resolve(style != null ? style.alpha : null, 1.0);
		final thickness = resolve(style != null ? style.size : null, 2.0);
		final fillAlpha = style != null && style.fillAlpha != null ? style.fillAlpha : 0.5;

		#if haxeui_html5
		renderSvgPath(fit, filled, color, alpha, thickness, fillAlpha);
		#else
		// Portable path: the graphics API of the other backends. Styles are set
		// before the path is opened - the SVG backend applies them when a path
		// is created.
		if (filled) {
			g.fillStyle(color, fillAlpha);
		} else {
			g.fillStyle(0x000000, 0);
		}
		g.strokeStyle(color, thickness, alpha);
		#if !(haxeui_heaps)
		g.beginPath();
		#end
		walkPath(fit, {
			moveTo: (x, y) -> g.moveTo(x, y),
			lineTo: (x, y) -> g.lineTo(x, y)
		});
		if (filled) {
			#if !(haxeui_heaps)
			g.closePath();
			#end
		}
		#end
	}

	/**
	 * Emits the geometry: every group becomes one subpath (`moveTo` once, then
	 * the group's points), so parts and rings stay apart. Projects nothing -
	 * `geoCalc.positionData` did that; this only maps the projected points onto
	 * the canvas through `fit`.
	 */
	function walkPath(fit:Fit, sink:PathSink):Void {
		for (i => group in geoCalc.dataByGroup) {
			if (group.length == 0 || isGroupHidden(i)) {
				continue;
			}
			var started = false;
			for (record in group) {
				final p = record.coords;
				if (p == null || !Math.isFinite(p.x) || !Math.isFinite(p.y)) {
					continue;
				}
				final x = fit.centerX + (p.x - fit.midX) * fit.scale;
				// Canvas y grows downwards, the projection's y grows north.
				final y = fit.centerY - (p.y - fit.midY) * fit.scale;
				if (started) {
					sink.lineTo(x, y);
				} else {
					sink.moveTo(x, y);
					started = true;
				}
			}
		}
	}

	#if haxeui_html5
	/**
	 * The html5 path: one `<path>` element per render, with the whole geometry
	 * serialized into a single `d` attribute (see the class doc for why).
	 */
	function renderSvgPath(fit:Fit, filled:Bool, color:Int, alpha:Float, thickness:Float, fillAlpha:Float):Void {
		final svg = svgElement();
		if (svg == null) {
			return;
		}
		final d = new StringBuf();
		walkPath(fit, {
			moveTo: (x, y) -> appendPoint(d, "M", x, y),
			lineTo: (x, y) -> appendPoint(d, "L", x, y)
		});
		if (filled) {
			// One trailing close: the fill rule closes every subpath anyway
			// (GeoJSON rings repeat their first vertex, so the strokes meet too).
			d.add("Z");
		}
		final path = js.Browser.document.createElementNS(SVG_NS, "path");
		path.setAttribute("d", d.toString());
		path.setAttribute("fill", filled ? cssColor(color, fillAlpha) : "none");
		path.setAttribute("stroke", cssColor(color, alpha));
		path.setAttribute("stroke-width", Std.string(thickness));
		path.setAttribute("stroke-linejoin", "round");
		svg.appendChild(path);
	}

	/** The `<svg>` element haxeui's html5 graphics impl creates for the canvas. */
	function svgElement():js.html.svg.SVGElement {
		final element = dataCanvas.element;
		if (element == null) {
			return null;
		}
		final nodes = element.getElementsByTagNameNS(SVG_NS, "svg");
		return nodes.length > 0 ? cast nodes.item(0) : null;
	}

	/** Appends `M`/`L` plus one-decimal coordinates (pixel scale is enough). */
	static function appendPoint(buffer:StringBuf, command:String, x:Float, y:Float):Void {
		buffer.add(command);
		buffer.add(Math.round(x * 10) / 10);
		buffer.add(" ");
		buffer.add(Math.round(y * 10) / 10);
		buffer.add(" ");
	}

	static function cssColor(color:Int, alpha:Float):String {
		final r = (color >> 16) & 0xFF;
		final g = (color >> 8) & 0xFF;
		final b = color & 0xFF;
		return alpha >= 1 ? 'rgb($r, $g, $b)' : 'rgba($r, $g, $b, $alpha)';
	}
	#end

	/**
	 * Hit testing is not wired up yet. The core geo calculation stores the
	 * projected point and the radian longitude/latitude per record, but not the
	 * trail's original values, so there is nothing to report as `values` here -
	 * picking needs the core record to keep them first. Returning nothing keeps
	 * the interaction layer honest (no hover, no tooltip) instead of reporting
	 * converted-back numbers.
	 */
	public function pick(local:Point, core:Point, corePerPixel:Float):Null<PickResult<Tx, Ty>> {
		return null;
	}

	public function setHovered(pick:Null<PickResult<Tx, Ty>>):Void {
		// No hover highlight until `pick` reports something.
	}

	public function redrawHover():Void {
		// No hover highlight until `pick` reports something.
	}

	public function buildEventObject(pick:PickResult<Tx, Ty>):EventObject {
		return {
			coords: [pick.corePoint],
			values: [pick.values.x, pick.values.y],
			color: pick.color,
			alpha: pick.alpha,
			size: pick.size,
			border: {
				thickness: Global(pick.borderThickness != null ? pick.borderThickness : 1),
				color: Global(pick.color),
				alpha: Global(pick.alpha)
			},
			render: null
		};
	}

	/**
	 * The canvas placement of the projected points: one uniform scale for both
	 * axes (so the projection is not stretched to the canvas aspect ratio),
	 * centred with `PADDING` of breathing room. Groups share it, so all parts of
	 * a map land in the same frame. Returns null when there is no finite point
	 * to fit.
	 */
	function fitOf(data:Array<Array<GeoData<Tx, Ty>>>):Null<Fit> {
		var minX = Math.POSITIVE_INFINITY;
		var maxX = Math.NEGATIVE_INFINITY;
		var minY = Math.POSITIVE_INFINITY;
		var maxY = Math.NEGATIVE_INFINITY;
		for (group in data) {
			for (record in group) {
				final p = record.coords;
				if (p == null || !Math.isFinite(p.x) || !Math.isFinite(p.y)) {
					continue;
				}
				minX = Math.min(minX, p.x);
				maxX = Math.max(maxX, p.x);
				minY = Math.min(minY, p.y);
				maxY = Math.max(maxY, p.y);
			}
		}
		if (minX > maxX || minY > maxY) {
			return null;
		}
		final spanX = maxX - minX;
		final spanY = maxY - minY;
		final availableW = parent.width * (1 - 2 * PADDING);
		final availableH = parent.height * (1 - 2 * PADDING);
		var scale:Float;
		if (spanX <= 0 && spanY <= 0) {
			// A single point (or several at the same spot): draw it unscaled.
			scale = 1;
		} else if (spanX <= 0) {
			scale = availableH / spanY;
		} else if (spanY <= 0) {
			scale = availableW / spanX;
		} else {
			scale = Math.min(availableW / spanX, availableH / spanY);
		}
		return {
			scale: scale,
			centerX: parent.width / 2,
			centerY: parent.height / 2,
			midX: (minX + maxX) / 2,
			midY: (minY + maxY) / 2
		};
	}

	/** True when the group at `groupIndex` is toggled off through the legend. */
	function isGroupHidden(groupIndex:Int):Bool {
		if (hiddenGroups == null || !hiddenGroups.keys().hasNext()) {
			return false;
		}
		final style = trailInfo.style;
		if (style == null || style.groups == null) {
			return false;
		}
		for (name => index in style.groups) {
			if (index == groupIndex && hiddenGroups.exists(name)) {
				return true;
			}
		}
		return false;
	}

	/** Stroke/fill color: the trail's first palette entry. */
	function strokeColor(style:TrailStyle):Int {
		final palette = style != null ? style.colorPalette : null;
		if (palette == null || palette.length == 0) {
			return 0x000000;
		}
		return palette[0];
	}

	static function resolve(value:StyleValue<Float>, fallback:Float):Float {
		if (value == null) {
			return fallback;
		}
		// Index 0: geo styles resolve globally; a PerPoint/PerGroup style
		// resolves against the first data point.
		return TrailStyleTools.resolve(value, 0, 0);
	}
}
