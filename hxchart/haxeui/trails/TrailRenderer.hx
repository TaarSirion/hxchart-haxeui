package hxchart.haxeui.trails;

import hxchart.core.chart.Invalidation;
import hxchart.core.events.EventLayer.EventObject;
import hxchart.core.interaction.PickResult;
import hxchart.core.trails.TrailInfo;
import hxchart.core.utils.Point;

/**
 * Common interface of the haxeui trail renderers (`Scatter`, `Bar`, `Pie`)
 * stored in `Chart.trails`. Keeps the renderer registry typed.
 *
 * Renderers are stage-gated: `refresh` re-runs only the pipeline stages that
 * the invalidation flags ask for (data -> setData+positionData+render,
 * style -> setData+render, layout -> render only). The first `setData` /
 * `positionData` run happens in the core calculation's constructor.
 */
interface TrailRenderer<Tx, Ty> {
	public var id:String;
	public var trailInfo:TrailInfo<Tx, Ty>;
	/** Group names toggled off (legend); renderers skip them in render + pick. */
	public var hiddenGroups:Map<String, Bool>;

	/** Points the renderer at a new trail info (e.g. after an update). */
	public function setTrailInfo(info:TrailInfo<Tx, Ty>):Void;

	/** Re-runs the pipeline stages requested by the flags. */
	public function refresh(flags:Invalidation):Void;

	/**
	 * Hit test in chart-body local coordinates (with the core-space point and
	 * the core-units-per-pixel scale provided by the interaction manager).
	 */
	public function pick(local:Point, core:Point, corePerPixel:Float):Null<PickResult<Tx, Ty>>;

	/**
	 * Sets the currently hovered element (null = none); renderers may use it
	 * to draw hover highlights on their next render.
	 */
	public function setHovered(pick:Null<PickResult<Tx, Ty>>):Void;

	/**
	 * Cheap redraw of just the hover highlight, called on every mouse move
	 * instead of a full `refresh`. Trails with few elements (bar, pie) re-render
	 * their data canvas; dense trails (line/scatter) draw on a dedicated overlay
	 * so the data canvas is untouched.
	 */
	public function redrawHover():Void;

	/** Builds the full event object for the picked element (custom hover hooks). */
	public function buildEventObject(pick:PickResult<Tx, Ty>):EventObject;
}