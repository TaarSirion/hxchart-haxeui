package hxchart.haxeui.trails;

import hxchart.core.chart.ChartStatus;
import hxchart.core.trails.TrailInfo;

/**
 * Common interface of the haxeui trail renderers (`Scatter`, `Bar`, `Pie`)
 * stored in `Chart.trails`. Keeps the renderer registry typed.
 */
interface TrailRenderer<Tx, Ty> {
	public var id:String;
	public var trailInfo:TrailInfo<Tx, Ty>;
	public function validateChart(status:ChartStatus):Void;
}