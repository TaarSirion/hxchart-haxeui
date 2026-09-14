package hxchart.haxeui.trails;

import hxchart.core.coordinates.CoordinateSystem;
import hxchart.haxeui.utils.ConvertCoords;
import hxchart.core.chart.Invalidation;
import hxchart.core.chart.InvalidationTools;
import hxchart.core.interaction.PickResult;
import hxchart.core.events.EventLayer.EventObject;
import haxe.ui.geom.Point;
import hxchart.core.styling.TrailStyle;
import hxchart.haxeui.axis.Axis;
import haxe.ui.util.Color;
import haxe.ui.components.Canvas;
import haxe.ui.containers.Absolute;
import hxchart.core.trails.TrailInfo;
import hxchart.core.trails.Bar in BarCalc;

using hxchart.core.utils.ArrayTools;
using Lambda;

class Bar<Tx, Ty> implements TrailRenderer<Tx, Ty> {
	public var id:String;

	public var parent:Absolute;
	public var dataCanvas:Canvas;
	public var colors:Array<Color>;
	public var axes:Axis;

	public var trailInfo:TrailInfo<Tx, Ty>;

	/** Group names toggled off (legend); renderers skip them in render + pick. */
	public var hiddenGroups:Map<String, Bool>;
	public var axisID:String;

	/** Element currently hovered (set by the chart's InteractionManager). */
	public var hoveredPick:Null<PickResult<Tx, Ty>>;

	public var barCalc:BarCalc<Tx, Ty>;

	public function new(trailInfo:TrailInfo<Tx, Ty>, axes:Axis, parent:Absolute, id:String, axisID:String, coordSystem:CoordinateSystem) {
		barCalc = new BarCalc(trailInfo, axes.axisCalc, coordSystem);
		barCalc.validateChart();

		valueGroups = [];
		xValues = [];
		yValues = [];

		this.parent = parent;
		dataCanvas = new Canvas();
		dataCanvas.id = id;
		dataCanvas.percentHeight = 100;
		dataCanvas.percentWidth = 100;
		this.id = id;
		if (axes != null) {
			this.axes = axes;
		}
		this.axisID = axisID;
		this.trailInfo = trailInfo;
	}

	/**
	 * Re-runs the pipeline stages requested by the flags.
	 */
	public function setTrailInfo(info:TrailInfo<Tx, Ty>):Void {
		trailInfo = info;
	}

	public function refresh(flags:Invalidation):Void {
		var canvasComponent = parent.findComponent(id, Canvas);
		if (canvasComponent != null) {
			dataCanvas = canvasComponent;
		}
		if (InvalidationTools.needsData(flags)) {
			barCalc.setData(trailInfo.data, trailInfo.style);
		}
		if (InvalidationTools.needsPosition(flags)) {
			barCalc.positionData(trailInfo.style);
		}
		if (InvalidationTools.needsRender(flags)) {
			render(trailInfo.style);
		}
	}

	public function pick(local:hxchart.core.utils.Point, core:hxchart.core.utils.Point, corePerPixel:Float):Null<PickResult<Tx, Ty>> {
		final pick = barCalc.pick(core, corePerPixel);
		return pick != null && isGroupHidden(pick.groupIndex) ? null : pick;
	}

	public function setHovered(pick:Null<PickResult<Tx, Ty>>):Void {
		hoveredPick = pick;
	}

	/** Redraws the hover highlight (full render: bars are few and cheap). */
	public function redrawHover():Void {
		render(trailInfo.style);
	}

	public function buildEventObject(pick:PickResult<Tx, Ty>):EventObject {
		final rec = barCalc.dataByGroup[pick.groupIndex][pick.pointIndex];
		return {
			coords: [rec.coord],
			values: [rec.values.x, rec.values.y],
			color: rec.color,
			alpha: rec.alpha,
			size: null,
			border: {
				thickness: Global(rec.borderWidth),
				color: Global(rec.borderColor),
				alpha: Global(rec.borderAlpha)
			},
			render: null
		};
	}

	var isXCategoric:Bool = false;
	var valueGroups:Array<Dynamic>;
	var xValues:Array<Dynamic>;
	var yValues:Array<Dynamic>;
	var groupNum:Int;

	public function render(style:TrailStyle):Void {
		var coordSystem = {
			zero: new Point(0, 0),
			width: parent.width,
			height: parent.height
		}
		dataCanvas.componentGraphics.clear();
		for (i => group in barCalc.dataByGroup) {
			if (isGroupHidden(i)) {
				continue;
			}
			for (j => dataRec in group) {
				if (!dataRec.allowed) {
					continue;
				}
				var coord = ConvertCoords.convertFromCore(barCalc.coordSystem, coordSystem, dataRec.coord);
				var width = ConvertCoords.convertSize(barCalc.coordSystem.start.x, barCalc.coordSystem.end.x, coordSystem.width, dataRec.width);
				var height = ConvertCoords.convertSize(barCalc.coordSystem.start.y, barCalc.coordSystem.end.y, coordSystem.height, dataRec.height);
				// Hover highlight: a thicker outline in the bar's fill color and
				// a slightly brighter fill; everything else draws as usual.
				if (hoveredPick != null && hoveredPick.groupIndex == i && hoveredPick.pointIndex == j) {
					dataCanvas.componentGraphics.strokeStyle(dataRec.color, (dataRec.borderWidth != null ? dataRec.borderWidth : 1) + 2, 0.9);
					dataCanvas.componentGraphics.fillStyle(dataRec.color, Math.min(dataRec.alpha + 0.25, 1.0));
				} else {
					dataCanvas.componentGraphics.fillStyle(dataRec.color, dataRec.alpha);
					dataCanvas.componentGraphics.strokeStyle(dataRec.borderColor, dataRec.borderWidth, dataRec.borderAlpha);
				}
				if (dataRec.values.x is Float) {
					dataCanvas.componentGraphics.rectangle(coord.x - width, coord.y - height, width, height);
				} else {
					dataCanvas.componentGraphics.rectangle(coord.x, coord.y, width, height);
				}
			}
		}
		var canvasComponent = parent.findComponent(id);
		if (canvasComponent == null) {
			parent.addComponent(dataCanvas);
		}
	};

	function isGroupHidden(groupIndex:Int):Bool {
		if (hiddenGroups == null || hiddenGroups.keys().hasNext() == false) {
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
}
