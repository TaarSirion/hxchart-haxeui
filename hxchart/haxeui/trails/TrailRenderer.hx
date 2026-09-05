package hxchart.haxeui.trails;

import hxchart.core.chart.Invalidation;
import hxchart.core.trails.TrailInfo;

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

	/** Points the renderer at a new trail info (e.g. after an update). */
	public function setTrailInfo(info:TrailInfo<Tx, Ty>):Void;

	/** Re-runs the pipeline stages requested by the flags. */
	public function refresh(flags:Invalidation):Void;
}