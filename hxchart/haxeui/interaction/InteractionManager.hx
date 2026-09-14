package hxchart.haxeui.interaction;

import haxe.ui.core.Component;
import haxe.ui.events.MouseEvent;
import haxe.ui.util.Timer;
import hxchart.core.events.ChartEvent;
import hxchart.core.events.EventBus;
import hxchart.core.spec.InteractionSpec;
import hxchart.core.tickinfo.NumericTickInfo;
import hxchart.core.tickinfo.DateTickInfo;
import hxchart.core.tickinfo.DomainEvent;
import hxchart.core.interaction.ZoomTools;
import hxchart.core.interaction.PickResult;
import hxchart.core.utils.Point;
import hxchart.core.utils.Utils;
import hxchart.haxeui.plot.Chart;
import hxchart.haxeui.trails.TrailRenderer;

/**
 * Central interaction layer of a chart (Plotly-style): registers mouse handlers
 * once, converts pointer positions into chart-body local and core coordinates,
 * queries the trail renderers' hit testers and dispatches typed `ChartEvent`s
 * on the chart's `EventBus`. Also owns the shared tooltip.
 *
 * This replaces the old per-trail hover machinery; and because pointer
 * positions are taken relative to the chart body (via screen coordinates), it
 * also fixes the hover offset the old code had in legend layouts.
 */
class InteractionManager {
	var chart:Chart<Dynamic, Dynamic>;
	var bus:EventBus<Dynamic, Dynamic>;
	var tooltip:Tooltip;
	var tooltipEnabled:Bool;

	var hideTimer:Timer;
	var currentOwner:TrailRenderer<Dynamic, Dynamic>;
	var currentPick:Null<PickResult<Dynamic, Dynamic>>;

	var zoomEnabled:Bool = false;
	var zoomAxes:Null<Array<String>> = null; // null = all axes
	#if haxeui_html5
	var wheelListener:Null<(js.html.Event) -> Void>;
	#end
	var dragging:Bool = false;
	var dragMoved:Bool = false;
	var dragStartLocal:Point;
	var dragStartDomains:Map<String, {min:Float, max:Float}> = [];
	var dragStartCores:Map<String, Point> = [];
	var lastClickTime:Float = 0;
	var lastClickLocal:Null<Point>;
	var lastMouse:Null<Point>;
	static inline final LINE_PICK_RADIUS:Float = 5;
	static inline final ZOOM_STEP:Float = 1.15;
	static inline final DOUBLE_CLICK_MS:Float = 350;
	/** How far zoom/pan may go past the original domain (fraction of its span). */
	static inline final ZOOM_OVERSHOOT:Float = 0.05;
	/** Tooltip hide delay (ms) after the pointer leaves the data; tune it to taste. */
	public static var tooltipHideDelayMs:Int = 5;

	public function new(chart:Chart<Dynamic, Dynamic>, bus:EventBus<Dynamic, Dynamic>, interactions:Array<InteractionSpec>) {
		this.chart = chart;
		this.bus = bus;
		tooltipEnabled = interactions.contains(Tooltip);
		for (interaction in interactions) {
			switch (interaction) {
				case Zoom(axes):
					zoomEnabled = true;
					zoomAxes = axes;
				case _:
			}
		}
		if (tooltipEnabled) {
			tooltip = new Tooltip();
			chart.chartBody.addComponent(tooltip);
		}
		chart.registerEvent(MouseEvent.MOUSE_MOVE, onMouseMove);
		chart.registerEvent(MouseEvent.MOUSE_OUT, onMouseOut);
		chart.registerEvent(MouseEvent.MOUSE_UP, onMouseClick);
		if (zoomEnabled) {
			chart.registerEvent(MouseEvent.MOUSE_DOWN, onMouseDown);
			// The body invites panning (grab), the drag communicates it.
			chart.chartBody.customStyle.cursor = "grab";
			#if haxeui_html5
			// haxeui's own wheel mapping clamps the delta to ±1 and mixes sign
			// conventions per browser; a raw DOM listener provides the real
			// deltaY and lets us preventDefault over the chart.
			wheelListener = function(ev:js.html.Event) {
				onRawWheel(cast(ev, js.html.WheelEvent));
			};
			chart.element.addEventListener("wheel", wheelListener);
			#else
			chart.registerEvent(MouseEvent.MOUSE_WHEEL, onMouseWheel);
			#end
		}
	}

	function onMouseMove(e:MouseEvent):Void {
		stopHideTimer();
		// The tooltip is mouse-transparent (pointer-events: none), so every
		// move updates the hover state; it can never freeze the logic.
		final local = chartBodyLocal(e);
		lastMouse = local;
		if (dragging) {
			panTo(local);
			return;
		}
		updateHover(local);
	}

	/**
	 * Re-evaluates the hover at the last known pointer position: called after
	 * zoom/pan rebuilds so the highlight and tooltip follow the zoomed state
	 * without waiting for a mouse move.
	 */
	public function refreshHover():Void {
		if (lastMouse == null || dragging) {
			return;
		}
		stopHideTimer();
		updateHover(lastMouse);
	}

	function updateHover(local:Point):Void {
		final found = pickAt(local);
		if (found != null) {
			// Compared before setHovered, which replaces currentPick/currentOwner.
			final sameElement = currentOwner == found.renderer && pickEquals(currentPick, found.pick);
			setHovered(found.renderer, found.pick);
			bus.dispatch(ChartEvent.Hover(found.pick));
			if (tooltipEnabled) {
				// Custom content components can be expensive to build: rebuild
				// only when the picked element changed — or, for line picks,
				// when the interpolated anchor moved. The tooltip still follows
				// the pointer on every move.
				if (!sameElement) {
					tooltip.setContent(contentFor(found.renderer, found.pick));
				}
				tooltip.showAt(local.x, local.y);
			}
		} else {
			setHovered(null, null);
			bus.dispatch(ChartEvent.Leave);
			if (tooltipEnabled) {
				hideAfterDelay();
			}
		}
	}

	function onMouseOut(e:MouseEvent):Void {
		// Moving between children (axis <-> canvas) also fires MOUSE_OUT on the
		// chart; ignore it while the pointer stays inside the chart body.
		final body = chart.chartBody;
		final inside = e.screenX >= body.screenLeft && e.screenX <= body.screenLeft + body.width
			&& e.screenY >= body.screenTop && e.screenY <= body.screenTop + body.height;
		if (inside) {
			return;
		}
		dragging = false;
		dragMoved = false;
		setHovered(null, null);
		bus.dispatch(ChartEvent.Leave);
		if (tooltipEnabled) {
			hideAfterDelay();
		}
	}

	function onMouseClick(e:MouseEvent):Void {
		final wasDrag = dragging && dragMoved;
		dragging = false;
		dragMoved = false;
		// The drag is over: back to the panning invitation.
		chart.chartBody.customStyle.cursor = "grab";
		// A pan-drag release does not count as a click, so it cannot arm the
		// double-click detector.
		if (wasDrag) {
			return;
		}
		// Double-click detection: two releases close together reset the zoomed
		// domains.
		final local = chartBodyLocal(e);
		final now = haxe.Timer.stamp() * 1000;
		if (lastClickLocal != null && now - lastClickTime <= DOUBLE_CLICK_MS
			&& Math.abs(local.x - lastClickLocal.x) <= 4 && Math.abs(local.y - lastClickLocal.y) <= 4) {
			lastClickTime = 0;
			lastClickLocal = null;
			resetZoom();
			return;
		}
		lastClickTime = now;
		lastClickLocal = local;

		final found = pickAt(local);
		if (found != null) {
			bus.dispatch(ChartEvent.Click(found.pick));
			final info = trailInfoFor(found.pick.traceId);
			if (info != null && info.events != null && info.events.onClick != null) {
				info.events.onClick(found.renderer.buildEventObject(found.pick));
			}
		}
	}

	function onMouseDown(e:MouseEvent):Void {
		dragging = true;
		dragMoved = false;
		dragStartLocal = chartBodyLocal(e);
		dragStartDomains = [];
		dragStartCores = [];
		chart.chartBody.customStyle.cursor = "grabbing";
		for (axisInfo in zoomableAxes()) {
			dragStartDomains.set(axisInfo.id, domainOf(axisInfo));
			dragStartCores.set(axisInfo.id, toCore(dragStartLocal));
		}
	}

	#if haxeui_html5
	/**
	 * Raw DOM wheel handler: the standard `deltaY` is unclamped and signed
	 * (negative = scroll up = zoom in), so the factor can be proportional to
	 * the actual scroll amount. Zooms around the cursor and prevents the page
	 * from scrolling while over the chart.
	 */
	function onRawWheel(ev:js.html.WheelEvent):Void {
		if (dragging) {
			return;
		}
		ev.preventDefault();
		final rect = chart.chartBody.element.getBoundingClientRect();
		final local = new Point(ev.clientX - rect.left, ev.clientY - rect.top);
		final modeScale = ev.deltaMode == 1 ? 16.0 : ev.deltaMode == 2 ? 400.0 : 1.0;
		final factor = Math.exp(ev.deltaY * modeScale * 0.0015);
		if (factor == 1) {
			return;
		}
		for (axisInfo in zoomableAxes()) {
			final domain = domainOf(axisInfo);
			// Rule 2 floor: zoom-in is a no-op at (or below) the minimum span;
			// zoom-out must still work to escape the floor.
			final minSpan = zoomMinSpan(axisInfo);
			if (factor < 1 && domain.max - domain.min <= minSpan) {
				continue;
			}
			final anchor = valueAt(axisInfo, local);
			final zoomed = ZoomTools.newDomain(domain.min, domain.max, anchor, factor);
			// Rule 1: bounded by the original domain plus a small overshoot.
			final original = chart.originalDomainOf(axisInfo.id);
			if (original == null) {
				continue;
			}
			final clamped = ZoomTools.clampZoom(zoomed.min, zoomed.max, original.min, original.max, minSpan, ZOOM_OVERSHOOT);
			// At the limit the clamped domain equals the current one: skip the
			// rebuild and the event instead of churning.
			if (clamped.min == domain.min && clamped.max == domain.max) {
				continue;
			}
			chart.setZoomDomain(axisInfo.id, clamped.min, clamped.max);
			bus.dispatch(ChartEvent.Zoom(axisInfo.id, clamped.min, clamped.max));
		}
		refreshHover();
	}
	#end

	#if !haxeui_html5
	function onMouseWheel(e:MouseEvent):Void {
		// Fallback for backends without a DOM wheel event: haxeui's clamped
		// delta with the webkit sign convention (positive = scroll up).
		final local = chartBodyLocal(e);
		final factor = e.delta > 0 ? 1 / ZOOM_STEP : ZOOM_STEP;
		for (axisInfo in zoomableAxes()) {
			final domain = domainOf(axisInfo);
			final minSpan = zoomMinSpan(axisInfo);
			if (factor < 1 && domain.max - domain.min <= minSpan) {
				continue;
			}
			final anchor = valueAt(axisInfo, local);
			final zoomed = ZoomTools.newDomain(domain.min, domain.max, anchor, factor);
			// Rule 1: bounded by the original domain plus a small overshoot.
			final original = chart.originalDomainOf(axisInfo.id);
			if (original == null) {
				continue;
			}
			final clamped = ZoomTools.clampZoom(zoomed.min, zoomed.max, original.min, original.max, minSpan, ZOOM_OVERSHOOT);
			if (clamped.min == domain.min && clamped.max == domain.max) {
				continue;
			}
			chart.setZoomDomain(axisInfo.id, clamped.min, clamped.max);
			bus.dispatch(ChartEvent.Zoom(axisInfo.id, clamped.min, clamped.max));
		}
		refreshHover();
	}
	#end

	function panTo(local:Point):Void {
		// Panning over data leaves the highlight under the cursor and the
		// tooltip behind: clear them once the drag actually starts moving so
		// neither lingers frozen while the content pans (the next mouse move
		// re-evaluates the hover).
		if (!dragMoved) {
			clearHover();
			if (tooltipEnabled) {
				tooltip.hide();
			}
		}
		for (axisInfo in zoomableAxes()) {
			final start = dragStartDomains.get(axisInfo.id);
			if (start == null) {
				continue;
			}
			// The pan rate follows the tick span (the domain maps linearly onto
			// it), so the content moves exactly with the cursor.
			final tickSpan = axisInfo.length - 2 * axisInfo.tickMargin;
			if (tickSpan <= 0) {
				continue;
			}
			final core = toCore(local);
			final coreStart = dragStartCores.get(axisInfo.id);
			final domain = axisInfo.rotation == 90
				? ZoomTools.panDomain(start.min, start.max, (coreStart.y - core.y) * (start.max - start.min) / tickSpan)
				: ZoomTools.panDomain(start.min, start.max, (coreStart.x - core.x) * (start.max - start.min) / tickSpan);
			if (coreStart.x != core.x || coreStart.y != core.y) {
				dragMoved = true;
			}
			// Rule 3: the window shifts back inside the original domain plus a
			// small overshoot.
			final original = chart.originalDomainOf(axisInfo.id);
			if (original == null) {
				continue;
			}
			final clamped = ZoomTools.clampPan(domain.min, domain.max, original.min, original.max, ZOOM_OVERSHOOT);
			// A pan keeps the tick step of the tick info being panned.
			chart.setZoomDomain(axisInfo.id, clamped.min, clamped.max, DomainEvent.PanDomain);
		}
	}

	function resetZoom():Void {
		chart.resetZoom();
		for (axisInfo in zoomableAxes()) {
			final domain = domainOf(axisInfo);
			bus.dispatch(ChartEvent.Zoom(axisInfo.id, domain.min, domain.max));
		}
		refreshHover();
	}

	/** Zoomable linear/date axes of non-pie trails, filtered by the spec's axis list. */
	function zoomableAxes():Array<hxchart.core.axis.AxisInfo> {
		final result:Array<hxchart.core.axis.AxisInfo> = [];
		for (info in chart.trailInfos) {
			switch (info.type) {
				case pie:
					continue; // pies have no axes to zoom
				case _:
			}
			for (axisInfo in info.axisInfo) {
				if (axisInfo.type != linear && axisInfo.type != date) {
					continue;
				}
				if (zoomAxes != null && !zoomAxes.contains(axisInfo.id)) {
					continue;
				}
				if (!result.contains(axisInfo)) {
					result.push(axisInfo);
				}
			}
		}
		return result;
	}

	/** Smallest zoomable span: 1/10000th of the original domain (100x depth). */
	function zoomMinSpan(axisInfo:hxchart.core.axis.AxisInfo):Float {
		final original = chart.originalDomainOf(axisInfo.id);
		if (original == null) {
			return 0.0;
		}
		return (original.max - original.min) * 0.0001;
	}

	function domainOf(axisInfo:hxchart.core.axis.AxisInfo):{min:Float, max:Float} {
		final tickInfo = axisInfo.tickInfo;
		if (Std.isOfType(tickInfo, NumericTickInfo)) {
			final numeric = cast(tickInfo, NumericTickInfo);
			return {min: numeric.min, max: numeric.max};
		}
		if (Std.isOfType(tickInfo, DateTickInfo)) {
			final dateInfo = cast(tickInfo, DateTickInfo);
			final dmin = dateInfo.min != null ? dateInfo.min : ticksMin(dateInfo);
			final dmax = dateInfo.max != null ? dateInfo.max : ticksMax(dateInfo);
			return {min: dmin.getTime(), max: dmax.getTime()};
		}
		return {min: 0.0, max: 1.0};
	}

	static function ticksMin(d:DateTickInfo):Date {
		return d.ticks.length > 0 ? d.ticks[0] : Date.fromTime(0);
	}

	static function ticksMax(d:DateTickInfo):Date {
		return d.ticks.length > 0 ? d.ticks[d.ticks.length - 1] : Date.fromTime(0);
	}

	/** The value under `local` on the given axis' current domain. */
	function valueAt(axisInfo:hxchart.core.axis.AxisInfo, local:Point):Float {
		final domain = domainOf(axisInfo);
		// The domain maps linearly onto the tick span (the ticks inset by the
		// tick margin on both ends), matching the axis tick layout exactly.
		final tickSpan = axisInfo.length - 2 * axisInfo.tickMargin;
		if (tickSpan <= 0) {
			return domain.min;
		}
		final core = toCore(local);
		final along = axisInfo.rotation == 90
			? core.y - (axisInfo.start.y + axisInfo.tickMargin)
			: core.x - (axisInfo.start.x + axisInfo.tickMargin);
		return domain.min + (along / tickSpan) * (domain.max - domain.min);
	}

	function chartBodyLocal(e:MouseEvent):Point {
		return new Point(e.screenX - chart.chartBody.screenLeft, e.screenY - chart.chartBody.screenTop);
	}

	function toCore(local:Point):Point {
		final body = chart.chartBody;
		final cs = chart.coreCoordinateSystem;
		final x = cs.start.x + (local.x / body.width) * (cs.end.x - cs.start.x);
		final y = cs.start.y + ((body.height - local.y) / body.height) * (cs.end.y - cs.start.y);
		return new Point(x, y);
	}

	function corePerPixel():Float {
		final body = chart.chartBody;
		if (body.width <= 0) {
			return 0.0;
		}
		final cs = chart.coreCoordinateSystem;
		return (cs.end.x - cs.start.x) / body.width;
	}

	/** Queries the renderers topmost-first (later trails draw on top). */
	function pickAt(local:Point):Null<{renderer:TrailRenderer<Dynamic, Dynamic>, pick:PickResult<Dynamic, Dynamic>}> {
		final body = chart.chartBody;
		if (body.width <= 0 || body.height <= 0) {
			return null;
		}
		final core = toCore(local);
		final scale = corePerPixel();
		var i = chart.trails.length - 1;
		while (i >= 0) {
			final renderer = chart.trails[i];
			if (renderer != null) {
				final pick = renderer.pick(local, core, scale);
				if (pick != null) {
					return {renderer: renderer, pick: pick};
				}
			}
			i--;
		}
		return null;
	}

	/** Moves the hover highlight to the newly picked renderer (redraws both). */
	function setHovered(renderer:TrailRenderer<Dynamic, Dynamic>, pick:Null<PickResult<Dynamic, Dynamic>>):Void {
		if (currentOwner == renderer && pickEquals(currentPick, pick)) {
			return;
		}
		// A pan/zoom rebuild replaces the renderers; the previous owner may be
		// gone. Never clear a renderer that is no longer part of the chart —
		// its canvases were removed and drawing on them would throw.
		if (currentOwner != null && currentOwner != renderer && chart.trails.indexOf(currentOwner) >= 0) {
			currentOwner.setHovered(null);
			currentOwner.redrawHover();
		}
		currentOwner = renderer;
		currentPick = pick;
		if (currentOwner != null) {
			currentOwner.setHovered(pick);
			currentOwner.redrawHover();
		}
	}

	/** Clears the hover highlight and drops the pick state (e.g. at drag start). */
	function clearHover():Void {
		if (currentOwner != null && chart.trails.indexOf(currentOwner) >= 0) {
			currentOwner.setHovered(null);
			currentOwner.redrawHover();
		}
		currentOwner = null;
		currentPick = null;
	}

	/**
	 * Same element AND same anchor: line picks re-render while sliding along a
	 * segment (the anchor moves), point picks skip the redraw entirely.
	 */
	function pickEquals(a:Null<PickResult<Dynamic, Dynamic>>, b:Null<PickResult<Dynamic, Dynamic>>):Bool {
		if (a == null || b == null) {
			return a == b;
		}
		return a.traceId == b.traceId && a.pointIndex == b.pointIndex && a.groupIndex == b.groupIndex && a.corePoint != null
			&& b.corePoint != null && a.corePoint.x == b.corePoint.x && a.corePoint.y == b.corePoint.y;
	}

	function contentFor(renderer:TrailRenderer<Dynamic, Dynamic>, pick:PickResult<Dynamic, Dynamic>):Component {
		final eventObject = renderer.buildEventObject(pick);
		final info = trailInfoFor(pick.traceId);
		if (info != null && info.events != null) {
			// Data-driven content: `onHover` may return an event object carrying
			// `render`; any other outcome (no hook, no render, non-component
			// result) keeps the standard content.
			if (info.events.onHover != null) {
				final custom = info.events.onHover(eventObject);
				if (custom != null && custom.render != null) {
					final content = custom.render();
					if (content is Component) {
						return cast content;
					}
				}
			}
			// Static content: a per-trail custom renderer, independent of the pick.
			if (info.events.customHoverRender != null) {
				final content = info.events.customHoverRender();
				if (content is Component) {
					return cast content;
				}
			}
		}
		return hxchart.haxeui.interaction.Tooltip.defaultContent(formatValue(pick.values.x, dateFormatFor(info, 0), pick.interpolated == true),
			formatValue(pick.values.y, dateFormatFor(info, 1), pick.interpolated == true), groupLabelFor(pick, info));
	}

	/**
	 * The group label for the tooltip, or null to omit the row: a single
	 * default-named ("1") grouping carries no information, anything explicit
	 * (several groups or a user-chosen name) is shown.
	 */
	function groupLabelFor(pick:PickResult<Dynamic, Dynamic>, info:hxchart.core.trails.TrailInfo<Dynamic, Dynamic>):Null<String> {
		if (pick.group == null || pick.group == "") {
			return null;
		}
		if (pick.group == "1" && info != null && info.style != null && info.style.groups != null) {
			var count = 0;
			for (_ in info.style.groups) {
				count++;
			}
			if (count <= 1) {
				return null;
			}
		}
		return pick.group;
	}

	/**
	 * The x (index 0) / y (index 1) axis' label date format, so hover dates
	 * render like the axis ticks; the tick default otherwise.
	 */
	function dateFormatFor(info:hxchart.core.trails.TrailInfo<Dynamic, Dynamic>, axisIndex:Int):String {
		final defaultFormat = "%Y-%m-%d";
		if (info == null || info.axisInfo == null || info.axisInfo.length <= axisIndex) {
			return defaultFormat;
		}
		final tickInfo = info.axisInfo[axisIndex].tickInfo;
		if (Std.isOfType(tickInfo, DateTickInfo)) {
			return cast(tickInfo, DateTickInfo).format;
		}
		return defaultFormat;
	}

	function formatValue(v:Dynamic, dateFormat:String = "%Y-%m-%d", interpolated:Bool = false):String {
		if (Std.isOfType(v, Date)) {
			return DateTools.format(cast v, dateFormat);
		}
		if (interpolated && Std.isOfType(v, Float)) {
			// Line hover values are interpolated floats: round the display to
			// two decimals (trailing zeros stripped), like the old hover box,
			// instead of printing the full binary float expansion.
			return Utils.floatToStringPrecision(v, 2);
		}
		return Std.string(v);
	}

	function trailInfoFor(traceId:String):Null<hxchart.core.trails.TrailInfo<Dynamic, Dynamic>> {
		for (info in chart.trailInfos) {
			if (info.id == traceId) {
				return info;
			}
		}
		return null;
	}

	function hideAfterDelay():Void {
		stopHideTimer();
		// Timer.delay self-stops after firing; a plain `new Timer(...)` would
		// keep repeating every tooltipHideDelayMs ms.
		hideTimer = Timer.delay(() -> {
			tooltip.hide();
			hideTimer = null;
		}, tooltipHideDelayMs);
	}

	function stopHideTimer():Void {
		if (hideTimer == null) {
			return;
		}
		hideTimer.stop();
		hideTimer = null;
	}

	/** Unregisters all handlers; called by the chart builder on destroy. */
	public function destroy():Void {
		dragging = false;
		chart.chartBody.customStyle.cursor = null;
		#if haxeui_html5
		if (wheelListener != null) {
			chart.element.removeEventListener("wheel", wheelListener);
			wheelListener = null;
		}
		#end
		stopHideTimer();
		chart.unregisterEvents(MouseEvent.MOUSE_MOVE);
		chart.unregisterEvents(MouseEvent.MOUSE_OUT);
		chart.unregisterEvents(MouseEvent.MOUSE_UP);
	}
}