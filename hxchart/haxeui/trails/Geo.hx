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
 * filled` closes the path and fills it with `fillAlpha` (a geofence/area),
 * the default draws the open polyline (a route/path) with the stroke width
 * taken from `style.size`, like the line trail does.
 */
class Geo<Tx, Ty> implements TrailRenderer<Tx, Ty> {
	public var id:String;

	public var parent:Absolute;
	public var dataCanvas:Canvas;

	/** Alias of `trailInfo`, matching the other renderers. */
	public var chartInfo:TrailInfo<Tx, Ty>;

	public var trailInfo:TrailInfo<Tx, Ty>;

	/**
	 * Group names toggled off (legend). Not used yet: the core geo calculation
	 * keeps one flat, ungrouped list of projected points.
	 */
	public var hiddenGroups:Map<String, Bool>;

	public var geoCalc:GeoCalc<Tx, Ty>;

	/** Fraction of the canvas kept free around the fitted geometry. */
	public static inline final PADDING:Float = 0.08;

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
		// Styles are set before the path is opened: on the SVG backend a path
		// picks up the current styles when it is created.
		if (filled) {
			g.fillStyle(color, style.fillAlpha != null ? style.fillAlpha : 0.5);
		} else {
			g.fillStyle(0x000000, 0);
		}
		g.strokeStyle(color, thickness, alpha);

		#if !(haxeui_heaps)
		g.beginPath();
		#end
		var started = false;
		for (data in geoCalc.dataByGroup) {
			final p = data.coords;
			if (p == null || !Math.isFinite(p.x) || !Math.isFinite(p.y)) {
				continue;
			}
			final x = fit.centerX + (p.x - fit.midX) * fit.scale;
			// Canvas y grows downwards, the projection's y grows north.
			final y = fit.centerY - (p.y - fit.midY) * fit.scale;
			if (started) {
				g.lineTo(x, y);
			} else {
				// An explicit moveTo: the SVG backend primes a fresh path with
				// the current position, which would otherwise draw a stray
				// segment into the first point.
				g.moveTo(x, y);
				started = true;
			}
		}
		if (filled) {
			#if !(haxeui_heaps)
			g.closePath();
			#end
		}
	}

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
	 * centred with `PADDING` of breathing room. Returns null when there is no
	 * finite point to fit.
	 */
	function fitOf(data:Array<GeoData<Tx, Ty>>):Null<{scale:Float, centerX:Float, centerY:Float, midX:Float, midY:Float}> {
		var minX = Math.POSITIVE_INFINITY;
		var maxX = Math.NEGATIVE_INFINITY;
		var minY = Math.POSITIVE_INFINITY;
		var maxY = Math.NEGATIVE_INFINITY;
		for (d in data) {
			final p = d.coords;
			if (p == null || !Math.isFinite(p.x) || !Math.isFinite(p.y)) {
				continue;
			}
			minX = Math.min(minX, p.x);
			maxX = Math.max(maxX, p.x);
			minY = Math.min(minY, p.y);
			maxY = Math.max(maxY, p.y);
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
