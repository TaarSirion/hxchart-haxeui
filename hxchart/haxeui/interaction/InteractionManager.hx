package hxchart.haxeui.interaction;

import haxe.ui.core.Component;
import haxe.ui.events.MouseEvent;
import haxe.ui.util.Timer;
import hxchart.core.chart.Invalidation;
import hxchart.core.chart.InvalidationFlag;
import hxchart.core.events.ChartEvent;
import hxchart.core.events.EventBus;
import hxchart.core.interaction.PickResult;
import hxchart.core.utils.Point;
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
	static inline final HIDE_DELAY:Int = 5;
	static inline final LINE_PICK_RADIUS:Float = 5;

	public function new(chart:Chart<Dynamic, Dynamic>, bus:EventBus<Dynamic, Dynamic>, tooltipEnabled:Bool) {
		this.chart = chart;
		this.bus = bus;
		this.tooltipEnabled = tooltipEnabled;
		if (tooltipEnabled) {
			tooltip = new Tooltip();
			chart.chartBody.addComponent(tooltip);
		}
		chart.registerEvent(MouseEvent.MOUSE_MOVE, onMouseMove);
		chart.registerEvent(MouseEvent.MOUSE_OUT, onMouseOut);
		chart.registerEvent(MouseEvent.MOUSE_UP, onMouseClick);
	}

	function onMouseMove(e:MouseEvent):Void {
		stopHideTimer();
		// The tooltip is mouse-transparent (pointer-events: none), so every
		// move updates the hover state; it can never freeze the logic.
		final local = chartBodyLocal(e);
		final found = pickAt(local);
		if (found != null) {
			setHovered(found.renderer, found.pick);
			bus.dispatch(ChartEvent.Hover(found.pick));
			if (tooltipEnabled) {
				tooltip.setContent(contentFor(found.renderer, found.pick));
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
		setHovered(null, null);
		bus.dispatch(ChartEvent.Leave);
		if (tooltipEnabled) {
			hideAfterDelay();
		}
	}

	function onMouseClick(e:MouseEvent):Void {
		final found = pickAt(chartBodyLocal(e));
		if (found != null) {
			bus.dispatch(ChartEvent.Click(found.pick));
			final info = trailInfoFor(found.pick.traceId);
			if (info != null && info.events != null && info.events.onClick != null) {
				info.events.onClick(found.renderer.buildEventObject(found.pick));
			}
		}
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
		if (currentOwner != null && currentOwner != renderer) {
			currentOwner.setHovered(null);
			currentOwner.refresh(renderOnly());
		}
		currentOwner = renderer;
		currentPick = pick;
		if (currentOwner != null) {
			currentOwner.setHovered(pick);
			currentOwner.refresh(renderOnly());
		}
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

	function renderOnly():Invalidation {
		final flags = new Invalidation();
		flags.mark(InvalidationFlag.Layout);
		return flags;
	}

	function contentFor(renderer:TrailRenderer<Dynamic, Dynamic>, pick:PickResult<Dynamic, Dynamic>):Component {
		final eventObject = renderer.buildEventObject(pick);
		final info = trailInfoFor(pick.traceId);
		if (info != null && info.events != null && info.events.onHover != null) {
			final custom = info.events.onHover(eventObject);
			if (custom != null && custom.render != null) {
				final content = custom.render();
				if (content is Component) {
					return cast content;
				}
			}
		}
		return Tooltip.defaultContent(formatValue(pick.values.x), formatValue(pick.values.y), pick.group);
	}

	function formatValue(v:Dynamic):String {
		if (Std.isOfType(v, Date)) {
			return DateTools.format(cast v, "%Y-%m-%d");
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
		// keep repeating every HIDE_DELAY ms.
		hideTimer = Timer.delay(() -> {
			tooltip.hide();
			hideTimer = null;
		}, HIDE_DELAY);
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
		stopHideTimer();
		chart.unregisterEvents(MouseEvent.MOUSE_MOVE);
		chart.unregisterEvents(MouseEvent.MOUSE_OUT);
		chart.unregisterEvents(MouseEvent.MOUSE_UP);
	}
}