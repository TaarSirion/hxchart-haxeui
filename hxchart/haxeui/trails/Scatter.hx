package hxchart.haxeui.trails;

import hxchart.core.utils.Utils;
import hxchart.core.tickinfo.NumericTickInfo;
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
	/** Hover highlight overlay, drawn on top of the data canvas so hover moves
	 * don't re-render the whole trail. */
	public var hoverCanvas:Canvas;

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

	/** Group names toggled off (legend); renderers skip them in render + pick. */
	public var hiddenGroups:Map<String, Bool>;

	public var colorPalette:Array<Int>;

	public var parent:Absolute;

	/** Element currently hovered (set by the chart's InteractionManager). */
	public var hoveredPick:Null<PickResult<Tx, Ty>>;

	/** Line hover pick radius in canvas pixels. */
	public static inline final LINE_PICK_RADIUS:Float = 5;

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
		hoverCanvas = new Canvas();
		hoverCanvas.id = id + "_hover";
		hoverCanvas.percentHeight = 100;
		hoverCanvas.percentWidth = 100;
		// The overlay is purely visual: it must never capture the pointer, or
		// it would freeze the chart's hover tracking (like the tooltip did).
		hoverCanvas.customStyle.pointerEvents = "none";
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
		var canvasComponent = parent.findComponent(id, Canvas);
		if (canvasComponent != null) {
			dataCanvas = canvasComponent;
		}
		var hoverComponent = parent.findComponent(id + "_hover", Canvas);
		if (hoverComponent != null) {
			hoverCanvas = hoverComponent;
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
			final pick = pickLine(local);
			return pick != null && isGroupHidden(pick.groupIndex) ? null : pick;
		}
		final pick = scatterCalc.pick(core, corePerPixel);
		return pick != null && isGroupHidden(pick.groupIndex) ? null : pick;
	}

	/**
	 * Line hover: the closest segment within the pick radius. The records
	 * outside the zoomed domain carry their extrapolated coords, so segments
	 * touching the plot boundary stay pickable; the reported values are
	 * interpolated at the anchor position on the segment (categorical axes
	 * keep the nearer record's value) and `pointIndex` stays the nearest
	 * vertex, while the anchor itself stays interpolated (for the drop line).
	 */
	function pickLine(local:hxchart.core.utils.Point):Null<PickResult<Tx, Ty>> {
		final coordSystem = {
			zero: new Point(0, 0),
			width: parent.width,
			height: parent.height
		};
		for (i => group in scatterCalc.dataByGroup) {
			if (isGroupHidden(i)) {
				continue;
			}
			for (j in 1...group.length) {
				if (!group[j].allowed && !group[j - 1].allowed) {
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
				final vertexIndex = t > 0.5 ? j : j - 1;
				final vertex = group[vertexIndex];
				final coreAnchor = new hxchart.core.utils.Point(group[j - 1].coord.x + t * (group[j].coord.x - group[j - 1].coord.x),
					group[j - 1].coord.y + t * (group[j].coord.y - group[j - 1].coord.y));
				return {
					traceId: chartInfo.id,
					pointIndex: vertexIndex,
					groupIndex: i,
					group: TrailStyleTools.groupNameFor(chartInfo.style.groups, i),
					values: scatterCalc.interpolateValues(group[j - 1], group[j], t),
					interpolated: true,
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

	public function render(style:TrailStyle) {
		// Both canvases must exist before the overlay draws on top of the data.
		if (parent.findComponent(id, Canvas) == null) {
			parent.addComponent(dataCanvas);
		}
		if (parent.findComponent(id + "_hover", Canvas) == null) {
			parent.addComponent(hoverCanvas);
		}
		renderPoints(style);
		drawHoverOverlay();
	}

	/**
	 * Cheap hover-highlight redraw (the InteractionManager calls this instead
	 * of a full `refresh` when the pick moves): only the overlay is cleared
	 * and redrawn, the trail data canvas is untouched.
	 */
	public function redrawHover():Void {
		drawHoverOverlay();
	}

	/** Draws the current hover highlight (if any) on the overlay canvas. */
	function drawHoverOverlay():Void {
		// A pan/zoom rebuild detaches the old overlay; never draw on it (the
		// back-end graphics would throw and blank the page).
		if (hoverCanvas == null || hoverCanvas.parentComponent == null) {
			return;
		}
		hoverCanvas.componentGraphics.clear();
		if (hoveredPick == null || hoveredPick.corePoint == null) {
			return;
		}
		// A hovered pick can outlive a data update; guard the record indices.
		if (hoveredPick.groupIndex < 0 || hoveredPick.groupIndex >= scatterCalc.dataByGroup.length) {
			return;
		}
		final group = scatterCalc.dataByGroup[hoveredPick.groupIndex];
		if (group == null || hoveredPick.pointIndex < 0 || hoveredPick.pointIndex >= group.length) {
			return;
		}
		final coordSystem = {
			zero: new Point(0, 0),
			width: parent.width,
			height: parent.height
		};
		final strokeThick = hoveredPick.borderThickness != null ? hoveredPick.borderThickness : 1;
		if (chartInfo.type == line) {
			// Drop line from the interpolated anchor (the line trail's hover
			// highlight).
			final anchor = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, hoveredPick.corePoint);
			final zero = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, new hxchart.core.utils.Point(0, zeroCoreY()));
			hoverCanvas.componentGraphics.strokeStyle(hoveredPick.color, strokeThick, 0.5);
			hoverCanvas.componentGraphics.moveTo(anchor.x, anchor.y);
			hoverCanvas.componentGraphics.lineTo(anchor.x, zero.y);
			// When vertex markers are shown, emphasize the hovered vertex.
			final vertex = group[hoveredPick.pointIndex];
			if (trailInfo.style != null && trailInfo.style.markers == true) {
				final p = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, vertex.coord);
				hoverCanvas.componentGraphics.strokeStyle(hoveredPick.color, strokeThick, 0.5);
				hoverCanvas.componentGraphics.fillStyle(hoveredPick.color, hoveredPick.alpha != null ? hoveredPick.alpha : 0.5);
				hoverCanvas.componentGraphics.circle(p.x, p.y, hoveredPick.size != null ? hoveredPick.size : 2);
			}
		} else {
			// Scatter: emphasize the hovered point.
			final p = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, hoveredPick.corePoint);
			hoverCanvas.componentGraphics.strokeStyle(hoveredPick.color, strokeThick, 0.5);
			hoverCanvas.componentGraphics.fillStyle(hoveredPick.color, hoveredPick.alpha != null ? hoveredPick.alpha : 0.5);
			hoverCanvas.componentGraphics.circle(p.x, p.y, hoveredPick.size != null ? hoveredPick.size : 2);
		}
	}

	function renderPoints(style:TrailStyle) {
		var coordSystem = {
			zero: new Point(0, 0),
			width: parent.width,
			height: parent.height
		};
		dataCanvas.componentGraphics.clear();
		if (chartInfo.type == line) {
			// The plot rect in core space (the tick span per axis): the line
			// polyline is clipped against it, so segments leaving the zoomed
			// domain visually continue in their direction instead of being
			// cut off.
			// The clip rect is the DOMAIN rect (the tick span per axis), not
			// the first/last tick positions: the ticks are interior grid points,
			// so clipping at them would cut the line short of the plot edge.
			final xInfo = axes.axisCalc.axesInfo[0];
			final yInfo = axes.axisCalc.axesInfo[1];
			final rectXMin = xInfo.start.x + xInfo.tickMargin;
			final rectXMax = rectXMin + (xInfo.length - 2 * xInfo.tickMargin);
			final rectYMin = yInfo.start.y + yInfo.tickMargin;
			final rectYMax = rectYMin + (yInfo.length - 2 * yInfo.tickMargin);
			for (j => group in scatterCalc.dataByGroup) {
				if (isGroupHidden(j)) {
					continue;
				}
				if (style.positionOption == filled) {
					dataCanvas.componentGraphics.fillStyle(group[0].color, style.fillAlpha != null ? style.fillAlpha : 0.5);
				} else {
					dataCanvas.componentGraphics.fillStyle(0x000000, 0);
				}
				dataCanvas.componentGraphics.strokeStyle(group[0].color, group[0].size, group[0].alpha);
				if (style.positionOption == filled) {
					// Open one <path> for the polyline so its area can be
					// filled. On the SVG backend fillStyle/strokeStyle only
					// attach to a path created by beginPath(); without it the
					// area fill is silently dropped and only the stroke line
					// shows (each lineTo becomes its own <line> element).
					dataCanvas.componentGraphics.beginPath();
				}
				var prevCore:Null<hxchart.core.utils.Point> = null;
				var firstCore:Null<hxchart.core.utils.Point> = null;
				var lastCore:Null<hxchart.core.utils.Point> = null;
				var lastEndX:Null<Float> = null;
				var lastEndY:Null<Float> = null;
				for (dataPoint in group) {
					final corePt = dataPoint.coord;
					if (prevCore != null) {
						final seg = TrailCalcs.clipSegmentToRect(prevCore.x, prevCore.y, corePt.x, corePt.y, rectXMin, rectXMax, rectYMin,
							rectYMax);
						if (seg != null) {
							final from = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem,
								new hxchart.core.utils.Point(seg.ax, seg.ay));
							final to = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem,
								new hxchart.core.utils.Point(seg.bx, seg.by));
							// Keep the polyline as ONE continuous subpath: only
							// moveTo on the first piece, or when a clipped gap
							// started a new piece that does not share its start
							// with the previous end. Consecutive visible pieces
							// share endpoints (from == previous to), so using
							// lineTo for them keeps the fill area one closed
							// path — closePath() then returns to the first core
							// point instead of to the second-to-last vertex.
							if (lastEndX == null || from.x != lastEndX || from.y != lastEndY) {
								dataCanvas.componentGraphics.moveTo(from.x, from.y);
							}
							dataCanvas.componentGraphics.lineTo(to.x, to.y);
							lastEndX = to.x;
							lastEndY = to.y;
							if (firstCore == null) {
								firstCore = new hxchart.core.utils.Point(seg.ax, seg.ay);
							}
							lastCore = new hxchart.core.utils.Point(seg.bx, seg.by);
						}
					}
					prevCore = corePt;
				}
				if (style.positionOption == filled) {
					// Close the filled area down to the zero line (a path was
					// opened above with beginPath). When no piece survived
					// clipping (firstCore/lastCore null), still close the empty
					// path so the renderer does not leak an open currentPath
					// into the next group / the markers.
					if (firstCore != null && lastCore != null) {
						final zeroY = zeroCoreY();
						final zr = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem,
							new hxchart.core.utils.Point(lastCore.x, zeroY));
						final zl = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem,
							new hxchart.core.utils.Point(firstCore.x, zeroY));
						final fs = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, firstCore);
						dataCanvas.componentGraphics.lineTo(zr.x, zr.y);
						dataCanvas.componentGraphics.lineTo(zl.x, zl.y);
						dataCanvas.componentGraphics.lineTo(fs.x, fs.y);
					}
					#if !(haxeui_heaps)
					dataCanvas.componentGraphics.closePath();
					#end
				}
				if (style.markers == true) {
					// Vertex markers (style.markers): a point at every allowed
					// vertex, sized and styled like a scatter point. The hover
					// highlight (overlay) re-emphasizes the hovered vertex.
					for (dataPoint in group) {
						if (!dataPoint.allowed) {
							continue;
						}
						final p = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, dataPoint.coord);
						dataCanvas.componentGraphics.strokeStyle(dataPoint.borderColor, dataPoint.borderThickness, dataPoint.borderAlpha);
						dataCanvas.componentGraphics.fillStyle(dataPoint.color, dataPoint.alpha);
						dataCanvas.componentGraphics.circle(p.x, p.y, dataPoint.size);
					}
				}
			}
		} else {
			for (i => group in scatterCalc.dataByGroup) {
				if (isGroupHidden(i)) {
					continue;
				}
				for (dataPoint in group) {
					if (!dataPoint.allowed) {
						continue;
					}
					final coord = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, dataPoint.coord);
					dataCanvas.componentGraphics.strokeStyle(dataPoint.borderColor, dataPoint.borderThickness, dataPoint.borderAlpha);
					dataCanvas.componentGraphics.fillStyle(dataPoint.color, dataPoint.alpha);
					dataCanvas.componentGraphics.circle(coord.x, coord.y, dataPoint.size);
				}
			}
		}
	}

	/**
	 * Core-space y of the zero line on the value axis: the value-fraction of 0,
	 * clamped into the tick span when zero lies outside the zoomed domain.
	 * Independent of the tick table, so interior-only tick sets work too.
	 */
	function zeroCoreY():Float {
		final yInfo = axes.axisCalc.axesInfo[1];
		final tickSpan = yInfo.length - 2 * yInfo.tickMargin;
		var fraction = 0.0;
		if (Std.isOfType(yInfo.tickInfo, NumericTickInfo)) {
			final numeric = cast(yInfo.tickInfo, NumericTickInfo);
			if (numeric.max != numeric.min) {
				fraction = (0 - numeric.min) / (numeric.max - numeric.min);
				fraction = fraction < 0 ? 0 : (fraction > 1 ? 1 : fraction);
			}
		}
		return yInfo.start.y + yInfo.tickMargin + fraction * tickSpan;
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
