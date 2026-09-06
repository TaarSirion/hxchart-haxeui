package hxchart.haxeui.trails;

import hxchart.core.utils.Utils;
import hxchart.core.coordinates.TrailCalcs;
import hxchart.core.trails.Scatter.ScatterDataPoint;
import hxchart.core.events.EventLayer.EventObject;
import hxchart.core.coordinates.CoordinateSystem;
import hxchart.haxeui.utils.ConvertCoords;
import hxchart.core.styling.TrailStyle;
import hxchart.core.styling.TrailStyle.TrailStyleTools;
import hxchart.core.styling.StyleValue;
import hxchart.core.chart.Invalidation;
import hxchart.core.chart.InvalidationTools;
import hxchart.core.interaction.PickResult;
import hxchart.core.trails.TrailInfo;
import hxchart.haxeui.axis.Axis;
import hxchart.core.optimization.OptimGrid;
import hxchart.core.optimization.Quadtree;
import haxe.ui.components.Canvas;
import haxe.ui.geom.Point;
import haxe.ui.containers.Absolute;
import hxchart.core.trails.Scatter in ScatterCalc;
import hxchart.core.optimization.OptimizationType;
import hxchart.core.tickinfo.DateTickInfo;

class Scatter<Tx, Ty> implements TrailRenderer<Tx, Ty> {
	public var id:String;
	public var axisID:String;
	public var axes:Axis;

	public var dataLayer:Absolute;
	public var dataCanvas:Canvas;

	var quadTree:Quadtree;
	var optimGrid:OptimGrid;
	var gridStep:Float = 1;
	var useOptimization:Bool;
	var keepHoverOn:Bool = false;

	public var scatterCalc:ScatterCalc<Tx, Ty>;

	@:allow(hxchart.tests)
	public var chartInfo:TrailInfo<Tx, Ty>;

	/** Alias of `chartInfo`, for the `TrailRenderer` interface. */
	public var trailInfo:TrailInfo<Tx, Ty>;

	public var colorPalette:Array<Int>;

	public var parent:Absolute;

	/** Element currently hovered (set by the chart's InteractionManager). */
	public var hoveredPick:Null<PickResult<Tx, Ty>>;

	var trailIndex:Int;

	public function new(chartInfo:TrailInfo<Tx, Ty>, axes:Axis, parent:Absolute, id:String, axisID:String, coordSystem:CoordinateSystem,
			trailIndex:Int) {
		scatterCalc = new ScatterCalc(chartInfo, axes.axisCalc, coordSystem);
		scatterCalc.validateChart();
		this.trailIndex = trailIndex;
		this.parent = parent;

		dataCanvas = new Canvas();
		dataCanvas.id = id;
		dataCanvas.percentHeight = 100;
		dataCanvas.percentWidth = 100;
		this.id = id;
		this.axisID = axisID;
		this.chartInfo = chartInfo;
		this.trailInfo = chartInfo;
		if (axes != null) {
			this.axes = axes;
		}
		if (chartInfo.optimizationInfo != null && chartInfo.optimizationInfo.reduceVia != null) {
			useOptimization = true;
			switch (chartInfo.optimizationInfo.reduceVia) {
				case OptimizationType.optimGrid:
					if (chartInfo.optimizationInfo.gridStep != null) {
						gridStep = chartInfo.optimizationInfo.gridStep;
					}
					optimGrid = new OptimGrid(parent.width, parent.height, gridStep);
				case OptimizationType.quadTree:
					quadTree = new Quadtree(new Region(0, parent.width, 0, parent.height));
			}
		}
	}

	/**
	 * Re-runs the pipeline stages requested by the flags.
	 */
	public function setTrailInfo(info:TrailInfo<Tx, Ty>):Void {
		chartInfo = info;
		trailInfo = info;
	}

	public function refresh(flags:Invalidation):Void {
		var canvasComponent = parent.findComponent(id);
		if (canvasComponent != null) {
			dataCanvas = canvasComponent;
		}
		if (InvalidationTools.needsData(flags)) {
			scatterCalc.setData(chartInfo.data, chartInfo.style);
		}
		if (InvalidationTools.needsPosition(flags)) {
			scatterCalc.positionData(chartInfo.style);
		}
		if (InvalidationTools.needsRender(flags)) {
			render(chartInfo.style);
		}
	}

	/**
	 * Hit test: nearest point via the core calculation, or - for line trails -
	 * the interpolated position on the closest segment (5px threshold).
	 */
	public function pick(local:hxchart.core.utils.Point, core:hxchart.core.utils.Point, corePerPixel:Float):Null<PickResult<Tx, Ty>> {
		if (chartInfo.type == line) {
			return pickLine(local);
		}
		return scatterCalc.pick(core, corePerPixel);
	}

	function pickLine(local:hxchart.core.utils.Point):Null<PickResult<Tx, Ty>> {
		final coordSystem = {
			zero: new Point(0, 0),
			width: parent.width,
			height: parent.height
		};
		for (i => group in scatterCalc.dataByGroup) {
			for (j in 1...group.length) {
				if (!group[j].allowed || !group[j - 1].allowed) {
					continue;
				}
				final c1 = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, group[j - 1].coord);
				final c2 = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, group[j].coord);
				final dx = c2.x - c1.x;
				final dy = c2.y - c1.y;
				final lenSq = dx * dx + dy * dy;
				var t = lenSq > 0 ? ((local.x - c1.x) * dx + (local.y - c1.y) * dy) / lenSq : 0.0;
				t = t < 0 ? 0 : (t > 1 ? 1 : t);
				final px = c1.x + t * dx;
				final py = c1.y + t * dy;
				final distSq = (local.x - px) * (local.x - px) + (local.y - py) * (local.y - py);
				if (distSq > LINE_PICK_RADIUS * LINE_PICK_RADIUS) {
					continue;
				}
				// The anchor stays interpolated (for the drop line); the values
				// are interpolated too, in the axis-appropriate type: numeric
				// axes yield Float, date axes Date, categorical axes fall back
				// to the nearest vertex's value.
				final vertexIndex = t > 0.5 ? j : j - 1;
				final vertex = group[vertexIndex];
				final coreAnchor = new hxchart.core.utils.Point(group[j - 1].coord.x + t * (group[j].coord.x - group[j - 1].coord.x),
					group[j - 1].coord.y + t * (group[j].coord.y - group[j - 1].coord.y));
				final xRaw:Any = switch (axes.axisCalc.axesInfo[0].type) {
					case linear:
						TrailCalcs.transformValueBetweenTicks(cast group[j - 1].values.x, cast group[j].values.x, px, c1.x, c2.x);
					case date:
						Date.fromTime(TrailCalcs.transformValueBetweenTicks(cast(group[j - 1].values.x, Date).getTime(),
							cast(group[j].values.x, Date).getTime(), px, c1.x, c2.x));
					case categorical:
						vertex.values.x;
				};
				final yRaw:Any = switch (axes.axisCalc.axesInfo[1].type) {
					case linear:
						TrailCalcs.transformValueBetweenTicks(cast group[j - 1].values.y, cast group[j].values.y, py, c1.y, c2.y);
					case date:
						Date.fromTime(TrailCalcs.transformValueBetweenTicks(cast(group[j - 1].values.y, Date).getTime(),
							cast(group[j].values.y, Date).getTime(), py, c1.y, c2.y));
					case categorical:
						vertex.values.y;
				};
				final xValue:Tx = cast xRaw;
				final yValue:Ty = cast yRaw;
				return {
					traceId: chartInfo.id,
					pointIndex: vertexIndex,
					groupIndex: i,
					group: TrailStyleTools.groupNameFor(chartInfo.style.groups, i),
					values: {x: xValue, y: yValue},
					color: vertex.color,
					alpha: 0.5,
					size: vertex.size,
					borderThickness: vertex.borderThickness,
					corePoint: coreAnchor
				};
			}
		}
		return null;
	}

	/**
	 * Sets the hovered element; the next line render draws the drop line.
	 */
	public function setHovered(pick:Null<PickResult<Tx, Ty>>):Void {
		hoveredPick = pick;
	}

	public function buildEventObject(pick:PickResult<Tx, Ty>):EventObject {
		final record = scatterCalc.dataByGroup[pick.groupIndex][pick.pointIndex];
		return {
			coords: [record.coord],
			values: [record.values.x, record.values.y],
			border: {
				thickness: Global(record.borderThickness),
				color: Global(record.borderColor),
				alpha: Global(record.borderAlpha)
			},
			alpha: record.alpha,
			color: record.color,
			size: record.size,
			render: null
		};
	}

	/** Pixel threshold for line hovers. */
	public static inline final LINE_PICK_RADIUS:Float = 5;

	public function render(style:TrailStyle) {
		renderPoints(style);
		final canvasComponent = parent.findComponent(id);
		if (canvasComponent == null) {
			parent.addComponent(dataCanvas);
		}
	}

	function renderPoints(style:TrailStyle) {
		final coordSystem = {
			zero: new Point(0, 0),
			width: parent.width,
			height: parent.height
		};
		dataCanvas.componentGraphics.clear();
		if (chartInfo.type == line) {
			for (j => group in scatterCalc.dataByGroup) {
				final start = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, group[0].coord);
				var last = start;
				if (style.positionOption == filled) {
					dataCanvas.componentGraphics.fillStyle(group[0].color, 0.5);
				} else {
					dataCanvas.componentGraphics.fillStyle(0x000000, 0);
				}
				dataCanvas.componentGraphics.strokeStyle(group[0].color, group[0].size, group[0].alpha);
				#if !(haxeui_heaps)
				dataCanvas.componentGraphics.beginPath();
				#end
				dataCanvas.componentGraphics.moveTo(last.x, last.y);
				for (dataPoint in group) {
					if (!dataPoint.allowed) {
						continue;
					}
					final coord = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, dataPoint.coord);
					dataCanvas.componentGraphics.lineTo(coord.x, coord.y);
					last = coord;
				}
				if (style.positionOption == filled) {
					final zeroY = axes.axisCalc.ticksPerInfo[1][axes.axisCalc.axesInfo[1].tickInfo.zeroIndex].middlePos.y;
					dataCanvas.componentGraphics.lineTo(last.x, zeroY);
					dataCanvas.componentGraphics.lineTo(start.x, zeroY);
					dataCanvas.componentGraphics.lineTo(start.x, start.y);
					#if !(haxeui_heaps)
					dataCanvas.componentGraphics.closePath();
					#end
				} else if (hoveredPick != null && hoveredPick.groupIndex == j && hoveredPick.corePoint != null) {
					// Hover highlight: drop line from the interpolated point to the zero axis.
					final anchor = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, hoveredPick.corePoint);
					final zero = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem,
						new hxchart.core.utils.Point(0, axes.axisCalc.ticksPerInfo[1][axes.axisCalc.axesInfo[1].tickInfo.zeroIndex].middlePos.y));
					dataCanvas.componentGraphics.strokeStyle(hoveredPick.color, hoveredPick.borderThickness != null ? hoveredPick.borderThickness : 1, 0.5);
					dataCanvas.componentGraphics.moveTo(anchor.x, anchor.y);
					dataCanvas.componentGraphics.lineTo(anchor.x, zero.y);
				}
			}
		} else {
			for (i => group in scatterCalc.dataByGroup) {
				for (j => dataPoint in group) {
					if (!dataPoint.allowed) {
						continue;
					}
					final coord = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, dataPoint.coord);
					if (hoveredPick != null && hoveredPick.groupIndex == i && hoveredPick.pointIndex == j) {
						dataCanvas.componentGraphics.strokeStyle(hoveredPick.color, hoveredPick.borderThickness != null ? hoveredPick.borderThickness : 1, 0.5);
						dataCanvas.componentGraphics.fillStyle(hoveredPick.color, hoveredPick.alpha != null ? hoveredPick.alpha : 0.5);
					} else {
						dataCanvas.componentGraphics.strokeStyle(dataPoint.borderColor, dataPoint.borderThickness, dataPoint.borderAlpha);
						dataCanvas.componentGraphics.fillStyle(dataPoint.color, dataPoint.alpha);
					}
					dataCanvas.componentGraphics.circle(coord.x, coord.y, dataPoint.size);
				}
			}
		}
	}

}
