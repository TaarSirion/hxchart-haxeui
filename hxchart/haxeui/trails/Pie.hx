package hxchart.haxeui.trails;

import haxe.ui.components.Canvas;
import haxe.ui.containers.Absolute;
import haxe.ui.util.Color;
import hxchart.core.trails.TrailInfo;
import hxchart.core.coordinates.CoordinateSystem;
import hxchart.core.trails.Pie in PieCalc;
import hxchart.core.chart.Invalidation;
import hxchart.core.chart.InvalidationTools;
import hxchart.core.interaction.PickResult;
import hxchart.core.interaction.PickResult;
import hxchart.core.events.EventLayer.EventObject;
import hxchart.core.styling.TrailStyle.TrailStyleTools;
import hxchart.core.styling.TrailStyle;
import hxchart.core.utils.Point;
import hxchart.core.utils.Trigonometry;

class Pie<Tx, Ty> implements TrailRenderer<Tx, Ty> {
    public var id:String;

	public var parent:Absolute;
	public var dataCanvas:Canvas;
	public var colors:Array<Color>;
	var isXCategoric:Bool = false;
	var valueGroups:Array<Dynamic>;
	var xValues:Array<Dynamic>;
	var yValues:Array<Dynamic>;
	var groupNum:Int;
	public var trailInfo:TrailInfo<Tx, Ty>;

	/** Group names toggled off (legend); renderers skip them in render + pick. */
	public var hiddenGroups:Map<String, Bool>;
	public var axisID:String;

	public var pieCalc:PieCalc<Tx, Ty>;
    public function new(trailInfo:TrailInfo<Tx, Ty>, parent:Absolute, id:String, coordSystem:CoordinateSystem) {
		pieCalc = new PieCalc(trailInfo, coordSystem);
		pieCalc.validateChart();

		valueGroups = [];
		xValues = [];
		yValues = [];

		this.parent = parent;
		dataCanvas = new Canvas();
		dataCanvas.id = id;
		dataCanvas.percentHeight = 100;
		dataCanvas.percentWidth = 100;
		this.id = id;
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
			pieCalc.setData(trailInfo.data, trailInfo.style);
		}
		if (InvalidationTools.needsPosition(flags)) {
			pieCalc.positionData(trailInfo.style);
		}
		if (InvalidationTools.needsRender(flags)) {
			render(trailInfo.style);
		}
	}

	public function pick(local:hxchart.core.utils.Point, core:hxchart.core.utils.Point, corePerPixel:Float):Null<PickResult<Tx, Ty>> {
		// The rendered pie is a circle at the canvas center with radius
		// min(width, height) / 2, so the hit test runs in canvas space (the
		// core-space pick would be an ellipse on non-square canvases).
		if (parent.width <= 0 || parent.height <= 0) {
			return null;
		}
		final cx = parent.width / 2;
		final cy = parent.height / 2;
		final radius = Math.min(parent.width, parent.height) / 2;
		final dx = local.x - cx;
		final dy = local.y - cy;
		if (dx * dx + dy * dy > radius * radius) {
			return null;
		}
		var angle = Math.atan2(-dy, dx) * 180 / Math.PI; // core-style ccw: canvas y is flipped
		if (angle < 0) {
			angle += 360;
		}
		for (i => group in pieCalc.dataByGroup) {
			if (isGroupHidden(i)) {
				continue;
			}
			for (j => dataPoint in group) {
				if (!dataPoint.allowed) {
					continue;
				}
				if (angle >= dataPoint.startAngle && angle < dataPoint.endAngle) {
					return {
						traceId: trailInfo.id,
						pointIndex: j,
						groupIndex: i,
						group: TrailStyleTools.groupNameFor(trailInfo.style.groups, i),
						values: {x: dataPoint.values.x, y: dataPoint.values.y},
						color: dataPoint.color,
						alpha: dataPoint.alpha,
						size: null,
						borderThickness: dataPoint.borderThickness,
						corePoint: pieCalc.sliceAnchor(i, j)
					};
				}
			}
		}
		return null;
	}

	public function setHovered(pick:Null<PickResult<Tx, Ty>>):Void {
		// No hover highlight yet.
	}

	public function buildEventObject(pick:PickResult<Tx, Ty>):EventObject {
		final rec = pieCalc.dataByGroup[pick.groupIndex][pick.pointIndex];
		return {
			coords: [pick.corePoint],
			values: [rec.values.x, rec.values.y],
			color: rec.color,
			alpha: rec.alpha,
			size: null,
			border: {
				thickness: Global(rec.borderThickness),
				color: Global(rec.borderColor),
				alpha: Global(rec.borderAlpha)
			},
			render: null
		};
	}

    public function render(style:TrailStyle):Void {
        var center:hxchart.core.utils.Point = new hxchart.core.utils.Point(parent.width / 2, parent.height / 2);
        var radius = Math.min(parent.width, parent.height) / 2;

		dataCanvas.componentGraphics.clear();
		for (i => group in pieCalc.dataByGroup) {
			if (isGroupHidden(i)) {
				continue;
			}
			for (dataPoint in group) {
				if (!dataPoint.allowed) {
					continue;
				}
                dataCanvas.componentGraphics.fillStyle(dataPoint.color, dataPoint.alpha);
				dataCanvas.componentGraphics.strokeStyle(dataPoint.borderColor, dataPoint.borderThickness, dataPoint.borderAlpha);
                #if !(haxeui_heaps)
				dataCanvas.componentGraphics.beginPath();
				#end
				dataCanvas.componentGraphics.moveTo(center.x, center.y);

                // The arc geometry (anchors + cubic control points) comes from the
                // shared Trigonometry calculation, positioned for this canvas.
                var segments = Trigonometry.calculateArc(dataPoint.startAngle, dataPoint.endAngle, center, radius);
				for (segment in segments) {
					dataCanvas.componentGraphics.lineTo(segment.anchor1.x, segment.anchor1.y);
					dataCanvas.componentGraphics.cubicCurveTo(segment.control1.x, segment.control1.y, segment.control2.x, segment.control2.y, segment.anchor2.x,
						segment.anchor2.y);
				}

				dataCanvas.componentGraphics.lineTo(center.x, center.y);
                #if !(haxeui_heaps)
                dataCanvas.componentGraphics.closePath();
                #end
			}
		}
		var canvasComponent = parent.findComponent(id);
		if (canvasComponent == null) {
			parent.addComponent(dataCanvas);
		}
    }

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
