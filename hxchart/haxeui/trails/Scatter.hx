package hxchart.haxeui.trails;

import hxchart.core.events.EventLayer.EventObject;
import haxe.ui.util.Timer;
import hxchart.core.coordinates.CoordinateSystem;
import haxe.ui.events.MouseEvent;
import hxchart.haxeui.utils.ConvertCoords;
import hxchart.core.styling.TrailStyle;
import hxchart.core.chart.ChartStatus;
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
import haxe.ui.util.Color;
import hxchart.core.trails.Scatter in ScatterCalc;
import hxchart.core.optimization.OptimizationType;

class Scatter {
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

	public var scatterCalc:ScatterCalc;

	@:allow(hxchart.tests)
	public var chartInfo:TrailInfo;

	public var colorPalette:Array<Int>;

	public var parent:Absolute;
	public var eventHandler:EventHandler;
	public var eventLayer:Absolute;

	public var hoverTimer:Timer;
	public var hoverElement:Point;
	public var hoverBox:Box;
	public var onHoverBox:Bool = false;
	public final hoverDelay:Int = 500;

	var eventCanvas:Canvas;

	var trailIndex:Int;

	public function new(chartInfo:TrailInfo, axes:Axis, parent:Absolute, id:String, axisID:String, eventHandler:EventHandler, coordSystem:CoordinateSystem,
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
		eventCanvas = new Canvas();
		eventCanvas.percentHeight = 100;
		eventCanvas.percentWidth = 100;
		eventLayer.addComponent(eventCanvas);

		hoverBox = new Box();
		hoverBox.percentHeight = 20;
		hoverBox.percentWidth = 10;
		hoverBox.hidden = true;
		hoverBox.addClass("default-hover-box");
		hoverBox.onMouseOut = function(e) {
			hoverBox.hidden = true;
			onHoverBox = false;
			stopTimer();
		};
		hoverBox.onMouseOver = function(e) {
			stopTimer();
			hoverBox.hidden = false;
			onHoverBox = true;
		}
		eventLayer.addComponent(hoverBox);

		eventLayer.styleSheet = new StyleSheet();
		eventLayer.styleSheet.addRule(new RuleElement(".default-hover-box", [
			new Directive("border-size", VDimension(PX(1))),
			new Directive("border-color", VColor(0x000000)),
			new Directive("border-style", VString("solid")),
			new Directive("background-color", VColor(0xf5f5f5)),
			new Directive("padding", VDimension(PX(10)))
		]));

		dataCanvas = new Canvas();
		dataCanvas.id = id;
		dataCanvas.percentHeight = 100;
		dataCanvas.percentWidth = 100;
		this.id = id;
		this.axisID = axisID;
		this.chartInfo = chartInfo;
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

	public function validateChart(status:ChartStatus) {
		var canvasComponent = parent.findComponent(id);
		if (canvasComponent != null) {
			dataCanvas = canvasComponent;
		}
		var canvasComponent = parent.findComponent(id + "_hover");
		if (canvasComponent != null) {
			eventLayer = canvasComponent;
		}
		render(chartInfo.style);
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

	function inHoverBox(eventPoint:Point, hoverBox:Box) {
		return eventPoint.x >= hoverBox.left
			&& eventPoint.x <= (hoverBox.left + hoverBox.width)
			&& eventPoint.y >= hoverBox.top
			&& eventPoint.y <= (hoverBox.top + hoverBox.height);
	}

	function hideHoverBox() {
		hoverBox.hidden = true;
	}

	function onHover(e:Any, coordSystem:HaxeUICoords) {
		if (e is MouseEvent) {
			if (hoverElement != null) {
				eventCanvas.componentGraphics.clear();
			}

			hoverElement = null;
			if (onHoverBox) {
				stopTimer();
				return;
			}
			var event:MouseEvent = e;
			var eventPoint = new Point(event.localX, event.localY);

			hoverBox.hidden = true;

			for (group in scatterCalc.dataByGroup) {
				for (dataPoint in group) {
					if (!dataPoint.allowed) {
						continue;
					}
					var coord = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, dataPoint.coord);
					if (inPointRadius(eventPoint, new Point(coord.x + parent.left, coord.y + parent.top), dataPoint.size + dataPoint.borderThickness)) {
						hoverElement = coord;
						stopTimer();
						var selectInfo:EventObject = {
							coords: [dataPoint.coord],
							border: {
								thickness: dataPoint.borderThickness,
								color: dataPoint.borderColor,
								alpha: dataPoint.borderAlpha
							},
							alpha: 0.5,
							color: dataPoint.color,
							size: dataPoint.size
						};

						if (chartInfo.events != null && chartInfo.events.onHover != null) {
							selectInfo = chartInfo.events.onHover(selectInfo);
						}
						eventCanvas.componentGraphics.strokeStyle(selectInfo.border.color, selectInfo.border.thickness, selectInfo.border.alpha);
						eventCanvas.componentGraphics.fillStyle(selectInfo.color, selectInfo.alpha);
						eventCanvas.componentGraphics.circle(coord.x, coord.y, selectInfo.size);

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

						return;
					}
				}
			}
			if (hoverElement == null) {
				stopTimer();
				startTimer();
			}
		}
	}

	public function render(style:TrailStyle) {
		var coordSystem = {
			zero: new Point(0, 0),
			width: parent.width,
			height: parent.height
		}

		trace(eventHandler.hoverHandlers.length);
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
		// eventHandler.clickHandlers.push(function(e) {
		// 	if (e is MouseEvent) {
		// 		var event:MouseEvent = e;
		// 		// clickLayer.componentGraphics.clear();
		// 		if (chartInfo.events != null && chartInfo.events.onClick != null) {
		// 			for (group in scatterCalc.dataByGroup) {
		// 				for (dataPoint in group) {
		// 					if (!dataPoint.allowed) {
		// 						continue;
		// 					}
		// 					if (inPointRadius(new Point(event.localX, event.localY), new Point(dataPoint.coord.x, dataPoint.coord.y),
		// 						dataPoint.size + dataPoint.borderThickness)) {
		// 						var selectInfo = chartInfo.events.onHover({
		// 							coords: [dataPoint.coord],
		// 							border: {
		// 								thickness: dataPoint.borderThickness,
		// 								color: dataPoint.borderColor,
		// 								alpha: dataPoint.borderAlpha
		// 							},
		// 							alpha: dataPoint.alpha,
		// 							color: dataPoint.color,
		// 							size: dataPoint.size
		// 						});
		// 						// hoverLayer.componentGraphics.strokeStyle(selectInfo.border.color, selectInfo.border.thickness, selectInfo.border.alpha);
		// 						// hoverLayer.componentGraphics.fillStyle(selectInfo.color, selectInfo.alpha);
		// 						// hoverLayer.componentGraphics.circle(selectInfo.coords[0].x, selectInfo.coords[0].y, selectInfo.size);
		// 					}
		// 				}
		// 			}
		// 			return;
		// 		}
		// 		for (group in scatterCalc.dataByGroup) {
		// 			for (dataPoint in group) {
		// 				if (!dataPoint.allowed) {
		// 					continue;
		// 				}
		// 				if (inPointRadius(new Point(event.localX, event.localY), new Point(dataPoint.coord.x, dataPoint.coord.y),
		// 					dataPoint.size + dataPoint.borderThickness)) {
		// 					// hoverLayer.componentGraphics.fillStyle(Color.fromString("#ffffff"), 0.5);
		// 					// hoverLayer.componentGraphics.circle(dataPoint.coord.x, dataPoint.coord.y, dataPoint.size);
		// 				}
		// 			}
		// 		}
		// 	}
		// });

		dataCanvas.componentGraphics.clear();
		if (chartInfo.type == line) {
			dataCanvas.componentGraphics.clear();
			for (group in scatterCalc.dataByGroup) {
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
				}
			}
		} else {
			for (group in scatterCalc.dataByGroup) {
				for (dataPoint in group) {
					if (!dataPoint.allowed) {
						continue;
					}
					var coord = ConvertCoords.convertFromCore(scatterCalc.coordSystem, coordSystem, dataPoint.coord);
					dataCanvas.componentGraphics.strokeStyle(dataPoint.borderColor, dataPoint.borderThickness, dataPoint.borderAlpha);
					dataCanvas.componentGraphics.fillStyle(dataPoint.color, dataPoint.alpha);
					dataCanvas.componentGraphics.circle(coord.x, coord.y, dataPoint.size);
				}
			}
		}
		var canvasComponent = parent.findComponent(id);
		if (canvasComponent == null) {
			parent.addComponent(dataCanvas);
			parent.addComponent(eventLayer);
			// parent.addComponent(clickLayer);
		}
	}

	private function inPointRadius(mouseCoords:Point, pointCenter:Point, size:Float) {
		var dist = Math.pow(pointCenter.x - mouseCoords.x, 2) + Math.pow(pointCenter.y - mouseCoords.y, 2);
		return dist <= Math.pow(size, 2);
	}
}
