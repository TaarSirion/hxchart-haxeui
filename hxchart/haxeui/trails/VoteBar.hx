package hxchart.haxeui.trails;

import hxchart.core.chart.Invalidation;
import hxchart.core.chart.InvalidationTools;
import hxchart.core.coordinates.CoordinateSystem;
import hxchart.core.events.EventLayer.EventObject;
import hxchart.core.interaction.PickResult;
import hxchart.core.styling.StyleValue;
import hxchart.core.styling.TrailStyle;
import hxchart.core.trails.TrailInfo;
import hxchart.core.trails.VoteBar in VoteBarCalc;
import hxchart.core.utils.Point as CorePoint;
import hxchart.haxeui.axis.Axis;
import hxchart.core.styling.ChartTheme;
import hxchart.haxeui.utils.ConvertCoords;
import haxe.ui.components.Canvas;
import haxe.ui.containers.Absolute;
import haxe.ui.geom.Point;
import haxe.ui.graphics.ComponentGraphics;
import haxe.ui.util.Color;

private typedef BarRect = {
	x:Float,
	y:Float,
	width:Float,
	height:Float
}

private typedef BarAppearance = {
	color:Int,
	alpha:Float,
	borderColor:Int,
	borderAlpha:Float,
	borderWidth:Float
}

/**
 * Draws a vote bar's horizontal category bars on its own data canvas: one
 * rounded bar per category over a full-length track, starting at the zero line
 * of the bar axis.
 */
class VoteBar<Tx, Ty> implements TrailRenderer<Tx, Ty> {
	static inline final BAR_CORNER_RADIUS:Float = 6;
	static inline final HOVER_FILL_BOOST:Float = 0.25;
	static inline final FULL_ALPHA:Int = 255;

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

	public var voteBarCalc:VoteBarCalc<Tx, Ty>;

	public function new(trailInfo:TrailInfo<Tx, Ty>, axes:Axis, parent:Absolute, id:String, axisID:String, coordSystem:CoordinateSystem) {
		voteBarCalc = new VoteBarCalc(trailInfo, axes.axisCalc, coordSystem);
		voteBarCalc.validateChart();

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

	public function setTrailInfo(info:TrailInfo<Tx, Ty>):Void {
		trailInfo = info;
		voteBarCalc.trailInfo = info;
	}

	public function refresh(flags:Invalidation):Void {
		var canvasComponent = parent.findComponent(id, Canvas);
		if (canvasComponent != null) {
			dataCanvas = canvasComponent;
		}
		if (InvalidationTools.needsData(flags)) {
			voteBarCalc.setData(trailInfo.data, trailInfo.style);
		}
		if (InvalidationTools.needsPosition(flags)) {
			voteBarCalc.positionData(trailInfo.style);
		}
		if (InvalidationTools.needsRender(flags)) {
			render(trailInfo.style);
		}
	}

	public function pick(local:hxchart.core.utils.Point, core:hxchart.core.utils.Point, corePerPixel:Float):Null<PickResult<Tx, Ty>> {
		final pick = voteBarCalc.pick(core, corePerPixel);
		return pick != null && HiddenGroups.isHidden(hiddenGroups, trailInfo.style, pick.groupIndex) ? null : pick;
	}

	public function setHovered(pick:Null<PickResult<Tx, Ty>>):Void {
		hoveredPick = pick;
	}

	public function redrawHover():Void {
		render(trailInfo.style);
	}

	public function buildEventObject(pick:PickResult<Tx, Ty>):EventObject {
		final record = voteBarCalc.data[pick.pointIndex];
		return {
			coords: [record.coord],
			values: [record.values.x, record.values.y],
			color: record.color,
			alpha: record.alpha,
			size: null,
			border: {
				thickness: Global(record.borderWidth),
				color: Global(record.borderColor),
				alpha: Global(record.borderAlpha)
			},
			render: null
		};
	}

	public function render(style:TrailStyle):Void {
		final coordSystem = {
			zero: new Point(0, 0),
			width: parent.width,
			height: parent.height
		}
		final graphics = dataCanvas.componentGraphics;
		graphics.clear();
		for (recordIndex => record in voteBarCalc.data) {
			if (HiddenGroups.isHidden(hiddenGroups, trailInfo.style, record.groupIndex)) {
				continue;
			}
			final coord = ConvertCoords.convertFromCore(voteBarCalc.coordSystem, coordSystem, record.coord);
			final trackStart = ConvertCoords.convertFromCore(voteBarCalc.coordSystem, coordSystem,
				new CorePoint(record.trackStart, record.coord.y));
			final width = ConvertCoords.convertSize(voteBarCalc.coordSystem.start.x, voteBarCalc.coordSystem.end.x, coordSystem.width, record.width);
			final trackWidth = ConvertCoords.convertSize(voteBarCalc.coordSystem.start.x, voteBarCalc.coordSystem.end.x, coordSystem.width, record.trackWidth);
			final height = ConvertCoords.convertSize(voteBarCalc.coordSystem.start.y, voteBarCalc.coordSystem.end.y, coordSystem.height, record.height);
			final track:BarRect = {x: trackStart.x, y: trackStart.y - height, width: trackWidth, height: height};
			fillRoundedRectangle(graphics, track, ChartTheme.trackColor);
			if (width <= 0) {
				continue;
			}
			final hovered = hoveredPick != null && hoveredPick.pointIndex == recordIndex;
			final alpha = hovered ? Math.min(record.alpha + HOVER_FILL_BOOST, 1.0) : record.alpha;
			final bar:BarRect = {x: coord.x - width, y: track.y, width: width, height: height};
			final appearance:BarAppearance = {
				color: record.color,
				alpha: alpha,
				borderColor: record.borderColor,
				borderAlpha: record.borderAlpha,
				borderWidth: record.borderWidth
			};
			drawBar(graphics, bar, appearance);
		}
		final canvasComponent = parent.findComponent(id);
		if (canvasComponent == null) {
			parent.addComponent(dataCanvas);
		}
	}

	static function drawBar(graphics:ComponentGraphics, bar:BarRect, appearance:BarAppearance):Void {
		final border = Math.min(appearance.borderWidth, Math.min(bar.width, bar.height) / 2);
		if (border <= 0 || appearance.borderAlpha <= 0) {
			fillRoundedRectangle(graphics, bar, blendColors(ChartTheme.trackColor, appearance.color, appearance.alpha));
			return;
		}
		final blendedBorder = blendColors(ChartTheme.trackColor, appearance.borderColor, appearance.borderAlpha);
		final inner:BarRect = {
			x: bar.x + border,
			y: bar.y + border,
			width: bar.width - 2 * border,
			height: bar.height - 2 * border
		};
		fillRoundedRectangle(graphics, bar, blendedBorder);
		fillRoundedRectangle(graphics, inner, blendColors(blendedBorder, appearance.color, appearance.alpha));
	}

	static function fillRoundedRectangle(graphics:ComponentGraphics, rect:BarRect, color:Int):Void {
		if (rect.width <= 0 || rect.height <= 0) {
			return;
		}
		final radius = Math.min(BAR_CORNER_RADIUS, Math.min(rect.width, rect.height) / 2);
		graphics.fillStyle(color, 1);
		graphics.rectangle(rect.x + radius, rect.y, rect.width - 2 * radius, rect.height);
		graphics.rectangle(rect.x, rect.y + radius, rect.width, rect.height - 2 * radius);
		graphics.circle(rect.x + radius, rect.y + radius, radius);
		graphics.circle(rect.x + rect.width - radius, rect.y + radius, radius);
		graphics.circle(rect.x + radius, rect.y + rect.height - radius, radius);
		graphics.circle(rect.x + rect.width - radius, rect.y + rect.height - radius, radius);
	}

	static function blendColors(background:Int, foreground:Int, alpha:Float):Int {
		final base:Color = background;
		final overlay:Color = foreground;
		final fraction = Math.max(0, Math.min(alpha, 1));
		return Color.fromComponents(
			Math.round(base.r + (overlay.r - base.r) * fraction),
			Math.round(base.g + (overlay.g - base.g) * fraction),
			Math.round(base.b + (overlay.b - base.b) * fraction),
			FULL_ALPHA
		).toInt();
	}
}
