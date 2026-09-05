package hxchart.haxeui.trails;

import hxchart.core.utils.Utils;
import hxchart.core.coordinates.TrailCalcs;
import hxchart.core.trails.Scatter.ScatterDataPoint;
import hxchart.core.events.EventLayer.EventObject;
import haxe.ui.containers.VBox;
import haxe.ui.components.Label;
import haxe.ui.util.Timer;
import hxchart.core.coordinates.CoordinateSystem;
import haxe.ui.events.MouseEvent;
import hxchart.haxeui.utils.ConvertCoords;
import hxchart.core.styling.TrailStyle;
import hxchart.core.styling.TrailStyle.TrailStyleTools;
import hxchart.core.styling.StyleValue;
import hxchart.core.chart.Invalidation;
import hxchart.core.chart.InvalidationTools;
import hxchart.core.trails.TrailInfo;
import hxchart.haxeui.axis.Axis;
import haxe.ui.containers.Box;
import haxe.ui.styles.elements.Directive;
import haxe.ui.styles.elements.RuleElement;
import haxe.ui.styles.StyleSheet;
import hxchart.core.events.EventLayer.EventHandler;
import hxchart.core.optimization.OptimGrid;
import hxchart.core.optimization.Quadtree;
import haxe.ui.components.Canvas;
import haxe.ui.geom.Point;
import haxe.ui.containers.Absolute;
import hxchart.core.trails.Scatter in ScatterCalc;
import hxchart.core.optimization.OptimizationType;
import hxchart.core.tickinfo.DateTickInfo;

typedef EventPointIndex = {
	groupIndex:Int,
	elementIndex:Int,
	values:{
		x:Any, y:Any
	}
}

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
	public var eventHandler:EventHandler;
	public var eventLayer:Absolute;

	public var hoverTimer:Timer;
	public var hoverElement:EventPointIndex;

	var defaultHoverInfoX:Label;
	var defaultHoverInfoY:Label;
	var defaultHoverInfoGroup:Label;
	var defaultHoverInfoContainer:VBox;

	var customEventInfo:EventObject;

	public var hoverBox:Box;
	public var onHoverBox:Bool = false;
	public final hoverDelay:Int = 500;

	var trailIndex:Int;

	public function new(chartInfo:TrailInfo<Tx, Ty>, axes:Axis, parent:Absolute, id:String, axisID:String, eventHandler:EventHandler, coordSystem:CoordinateSystem,
			trailIndex:Int) {
		scatterCalc = new ScatterCalc(chartInfo, axes.axisCalc, coordSystem);
		scatterCalc.validateChart();
		this.trailIndex = trailIndex;
		this.parent = parent;
		this.eventHandler = eventHandler;

		eventLayer = new Absolute();
		eventLayer.id = id + "_hover";
		eventLayer.percentHeight = 100;
		eventLayer.percentWidth = 100;

		hoverBox = new Box();
		hoverBox.hidden = true;
		hoverBox.addClass("default-hover-box");
		hoverBox.onMouseOut = function(e) {
			if (chartInfo.type == line) {
				return;
			}
			hoverBox.hidden = true;
			onHoverBox = false;
			stopTimer();
		};
		hoverBox.onMouseOver = function(e) {
			if (chartInfo.type == line) {
				return;
			}
			stopTimer();
			hoverBox.hidden = false;
			onHoverBox = true;
		}
		eventLayer.addComponent(hoverBox);
		defaultHoverInfoContainer = new VBox();
		defaultHoverInfoX = new Label();
		defaultHoverInfoX.addClass("default-hover-text");
		defaultHoverInfoY = new Label();
		defaultHoverInfoY.addClass("default-hover-text");
		defaultHoverInfoGroup = new Label();
		defaultHoverInfoGroup.addClass("default-hover-text");
		defaultHoverInfoContainer.addComponent(defaultHoverInfoX);
		defaultHoverInfoContainer.addComponent(defaultHoverInfoY);
		defaultHoverInfoContainer.addComponent(defaultHoverInfoGroup);

		eventLayer.styleSheet = new StyleSheet();
		eventLayer.styleSheet.addRule(new RuleElement(".default-hover-box", [
			new Directive("border-size", VDimension(PX(1))),
			new Directive("border-color", VColor(0x000000)),
			new Directive("border-style", VString("solid")),
			new Directive("background-color", VColor(0xf5f5f5)),
			new Directive("padding", VDimension(PX(10)))
		]));
		eventLayer.styleSheet.addRule(new RuleElement(".default-hover-text", [new Directive("color", VColor(0x000000))]));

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
		var hoverComponent = parent.findComponent(id + "_hover");
		if (hoverComponent != null) {
			eventLayer = hoverComponent;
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

	function stopTimer() {
		if (hoverTimer == null) {
			return;
		}
		hoverTimer.stop();
		hoverTimer = null;
	}

	function startTimer() {
		hoverTimer = new Timer(hoverDelay, hideHoverBox);
	}

	function hideHoverBox() {
		hoverBox.hidden = true;
	}

	function defaultHoverRender() {
		defaultHoverInfoX.text = "X: " + Std.string(hoverElement.values.x);
		defaultHoverInfoY.text = "Y: " + Std.string(hoverElement.values.y);
		defaultHoverInfoGroup.text = "Group: " + hoverElement.groupIndex;
		return defaultHoverInfoContainer;
	}

	function onHover(e:Any, coordSystem:HaxeUICoords) {
		if (e is MouseEvent) {
			hoverElement = null;
			if (onHoverBox) {
				stopTimer();
				return;
			}
			var event:MouseEvent = e;
			var eventPoint = new Point(event.localX, event.localY);
			hoverBox.hidden = true;

			if (chartInfo.type == line) {
				onLineHover(eventPoint, coordSystem);
				if (hoverElement == null) {
					renderPoints(chartInfo.style);
				}
				return;
			}
			for (i => group in scatterCalc.dataByGroup) {
				for (j => dataPoint in group) {
					if (!dataPoint.allowed) {
						continue;
					}
					var coord = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, dataPoint.coord);
					if (inPointRadius(eventPoint, new Point(coord.x + parent.left, coord.y + parent.top), dataPoint.size + dataPoint.borderThickness)) {
						hoverElement = {
							groupIndex: i,
							elementIndex: j,
							values: dataPoint.values
						};
						stopTimer();

						if (chartInfo.events != null && chartInfo.events.onHover != null) {
							customEventInfo = chartInfo.events.onHover({
								coords: [dataPoint.coord],
								values: [dataPoint.values.x, dataPoint.values.y],
								border: {
									thickness: Global(dataPoint.borderThickness),
									color: Global(dataPoint.borderColor),
									alpha: Global(dataPoint.borderAlpha)
								},
								alpha: dataPoint.alpha,
								color: dataPoint.color,
								size: dataPoint.size,
								render: chartInfo.events.customHoverRender != null ? chartInfo.events.customHoverRender : defaultHoverRender
							});
						} else {
							customEventInfo = {
								coords: [dataPoint.coord],
								values: [dataPoint.values.x, dataPoint.values.y],
								border: {
									thickness: Global(dataPoint.borderThickness),
									color: Global(dataPoint.borderColor),
									alpha: Global(0.5)
								},
								alpha: 0.5,
								color: dataPoint.color,
								size: dataPoint.size,
								render: defaultHoverRender
							};
						}
						renderPoints(chartInfo.style);

						hoverBox.left = coord.x + 4;
						hoverBox.top = coord.y + 4;
						hoverBox.hidden = false;
						if ((hoverBox.left + hoverBox.width) >= (parent.left + parent.width)) {
							hoverBox.left = parent.left + parent.width - (hoverBox.width + 10);
						}
						if (hoverBox.left <= parent.left) {
							hoverBox.left = parent.left + 10;
						}
						if (hoverBox.top <= parent.top) {
							hoverBox.top = parent.top + 10;
						}
						if ((hoverBox.top + hoverBox.height) >= (parent.top + parent.height)) {
							hoverBox.top = parent.top + parent.height - (hoverBox.height + 10);
						}
						if (hoverBox.numComponents == 0) {
							hoverBox.addComponent(customEventInfo.render());
						} else {
							hoverBox.childComponents[0] = customEventInfo.render();
						}
						return;
					}
				}
			}
			if (hoverElement == null) {
				renderPoints(chartInfo.style);
				stopTimer();
				startTimer();
			}
		}
	}

	function isOutBounds(point:Point, start:Point, end:Point) {
		if (start.x <= end.x && start.y <= end.y) {
			return point.x < start.x || point.y < start.y || point.x > end.x || point.y > end.y;
		} else if (start.x <= end.x && start.y > end.y) {
			return point.x < start.x || point.y > start.y || point.x > end.x || point.y < end.y;
		} else if (start.x > end.x && start.y <= end.y) {
			return point.x > start.x || point.y < start.y || point.x < end.x || point.y > end.y;
		} else {
			return point.x > start.x || point.y > start.y || point.x < end.x || point.y < end.y;
		}
	}

	function coordsToValue(coord:Float, lowValue:Dynamic, lowCoord:Float, highValue:Dynamic, highCoord:Float, ?dateFormat:String) {
		if (Std.isOfType(lowValue, Date) && Std.isOfType(highValue, Date)) {
			var lowTime = cast(lowValue, Date).getTime();
			var highTime = cast(highValue, Date).getTime();
			var interpolated = TrailCalcs.transformValueBetweenTicks(lowTime, highTime, coord, lowCoord, highCoord);
			return std.DateTools.format(Date.fromTime(interpolated), dateFormat != null ? dateFormat : "%Y-%m-%d");
		}
		return Utils.floatToStringPrecision(TrailCalcs.transformValueBetweenTicks(lowValue, highValue, coord, lowCoord, highCoord), 2);
	}

	function getDateFormat(axisIndex:Int):String {
		var info = axes.axisCalc.axesInfo[axisIndex];
		if (info.tickInfo != null && Std.isOfType(info.tickInfo, DateTickInfo)) {
			return cast(info.tickInfo, DateTickInfo).format;
		}
		return null;
	}

	function onLineHover(eventPoint:Point, coordSystem:HaxeUICoords) {
		for (i => group in scatterCalc.dataByGroup) {
			for (j in 1...group.length) {
				var coord1 = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, group[j - 1].coord);
				var coord2 = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, group[j].coord);
				var dxl = coord2.x - coord1.x;
				var dyl = coord2.y - coord1.y;
				var a = dyl / dxl;
				var b = coord1.y - a * coord1.x;
				var trueY = a * eventPoint.x + b;

				if (Math.abs(eventPoint.y - trueY) >= 5 || isOutBounds(eventPoint, coord1, coord2)) {
					continue;
				}

				var x = coordsToValue(eventPoint.x, group[j - 1].values.x, coord1.x, group[j].values.x, coord2.x, getDateFormat(0));
				var y = coordsToValue(trueY, group[j - 1].values.y, coord1.y, group[j].values.y, coord2.y, getDateFormat(1));
				hoverElement = {
					groupIndex: i,
					values: {
						x: x,
						y: y
					},
					elementIndex: 0
				}

				customEventInfo = {
					coords: [new hxchart.core.utils.Point(eventPoint.x, trueY)],
					values: [x, y],
					border: {
						thickness: Global(group[j].borderThickness),
						color: Global(group[j].borderColor),
						alpha: Global(0.5)
					},
					alpha: 0.5,
					color: group[j].color,
					size: group[j].size,
					render: defaultHoverRender
				};
				renderPoints(chartInfo.style);
				hoverBox.left = eventPoint.x + 4;
				hoverBox.top = eventPoint.y + 4;
				hoverBox.hidden = false;
				if ((hoverBox.left + hoverBox.width) >= (parent.left + parent.width)) {
					hoverBox.left = parent.left + parent.width - (hoverBox.width + 10);
				}
				if (hoverBox.left <= parent.left) {
					hoverBox.left = parent.left + 10;
				}
				if (hoverBox.top <= parent.top) {
					hoverBox.top = parent.top + 10;
				}
				if ((hoverBox.top + hoverBox.height) >= (parent.top + parent.height)) {
					hoverBox.top = parent.top + parent.height - (hoverBox.height + 10);
				}
				if (hoverBox.numComponents == 0) {
					hoverBox.addComponent(customEventInfo.render());
				} else {
					hoverBox.childComponents[0] = customEventInfo.render();
				}
				return;
			}
		}
	}

	public function render(style:TrailStyle) {
		var coordSystem = {
			zero: new Point(0, 0),
			width: parent.width,
			height: parent.height
		};

		if (eventHandler.hoverHandlers.length < (trailIndex + 1)) {
			// Hover event handling
			eventHandler.hoverHandlers.push(function(e) {
				onHover(e, coordSystem);
			});
		} else {
			eventHandler.hoverHandlers[trailIndex] = function(e) {
				onHover(e, coordSystem);
			};
		}
		// Click event handling

		// Render Points
		renderPoints(style);
		var canvasComponent = parent.findComponent(id);
		if (canvasComponent == null) {
			parent.addComponent(dataCanvas);
			parent.addComponent(eventLayer);
			// parent.addComponent(clickLayer);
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
			for (j => group in scatterCalc.dataByGroup) {
				var start = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, group[0].coord);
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
				for (i => dataPoint in group) {
					if (!dataPoint.allowed) {
						continue;
					}
					var coord = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, dataPoint.coord);
					dataCanvas.componentGraphics.lineTo(coord.x, coord.y);
					last = coord;
				}
				if (style.positionOption == filled) {
					dataCanvas.componentGraphics.lineTo(last.x, axes.axisCalc.ticksPerInfo[1][axes.axisCalc.axesInfo[1].tickInfo.zeroIndex].middlePos.y);
					dataCanvas.componentGraphics.lineTo(start.x, axes.axisCalc.ticksPerInfo[1][axes.axisCalc.axesInfo[1].tickInfo.zeroIndex].middlePos.y);
					dataCanvas.componentGraphics.lineTo(start.x, start.y);
					#if !(haxeui_heaps)
					dataCanvas.componentGraphics.closePath();
					#end
				} else {
					if (hoverElement != null && hoverElement.groupIndex == j) {
						var p = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem,
							new hxchart.core.utils.Point(0, axes.axisCalc.ticksPerInfo[1][axes.axisCalc.axesInfo[1].tickInfo.zeroIndex].middlePos.y));
						dataCanvas.componentGraphics.moveTo(last.x, last.y);
						#if !(haxeui_heaps)
						dataCanvas.componentGraphics.beginPath();
						#end
						dataCanvas.componentGraphics.moveTo(customEventInfo.coords[0].x, customEventInfo.coords[0].y);
						dataCanvas.componentGraphics.strokeStyle(TrailStyleTools.resolve(customEventInfo.border.color, 0), TrailStyleTools.resolve(customEventInfo.border.thickness, 0), TrailStyleTools.resolve(customEventInfo.border.alpha, 0));

						dataCanvas.componentGraphics.lineTo(customEventInfo.coords[0].x, p.y);
					}
				}
			}
		} else {
			for (i => group in scatterCalc.dataByGroup) {
				for (j => dataPoint in group) {
					if (!dataPoint.allowed) {
						continue;
					}
					var coord = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, dataPoint.coord);
					if (hoverElement != null && hoverElement.groupIndex == i && hoverElement.elementIndex == j) {
						dataCanvas.componentGraphics.strokeStyle(TrailStyleTools.resolve(customEventInfo.border.color, 0), TrailStyleTools.resolve(customEventInfo.border.thickness, 0), TrailStyleTools.resolve(customEventInfo.border.alpha, 0));
						dataCanvas.componentGraphics.fillStyle(customEventInfo.color, customEventInfo.alpha);
					} else {
						dataCanvas.componentGraphics.strokeStyle(dataPoint.borderColor, dataPoint.borderThickness, dataPoint.borderAlpha);
						dataCanvas.componentGraphics.fillStyle(dataPoint.color, dataPoint.alpha);
					}
					dataCanvas.componentGraphics.circle(coord.x, coord.y, dataPoint.size);
				}
			}
		}
	}

	private function inPointRadius(mouseCoords:Point, pointCenter:Point, size:Float) {
		var dist = Math.pow(pointCenter.x - mouseCoords.x, 2) + Math.pow(pointCenter.y - mouseCoords.y, 2);
		return dist <= Math.pow(size, 2);
	}
}
