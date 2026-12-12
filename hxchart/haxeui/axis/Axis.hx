package hxchart.haxeui.axis;

import hxchart.haxeui.utils.ConvertCoords;
import hxchart.haxeui.colors.ChartTheme;
import hxchart.core.utils.Trigonometry;
import haxe.ds.Vector;
import hxchart.core.utils.ArrayTools;
import haxe.ui.styles.elements.Directive;
import haxe.ui.styles.elements.RuleElement;
import haxe.ui.components.Label;
import haxe.Exception;
import haxe.ui.styles.StyleSheet;
import haxe.Timer;
import haxe.ui.util.Color;
import haxe.ui.behaviours.Behaviour;
import haxe.ui.layouts.DefaultLayout;
import haxe.ui.util.Variant;
import haxe.ui.core.CompositeBuilder;
import haxe.ui.containers.Absolute;
import haxe.ui.components.Canvas;
import hxchart.core.tick.Tick;
import haxe.ui.geom.Point;
import haxe.ui.behaviours.DefaultBehaviour;
import hxchart.core.axis.Axis in AxisCalc;
import hxchart.haxeui.utils.ConvertCoords.HaxeUICoords;
import hxchart.core.axis.AxisTitle;
import hxchart.core.axis.AxisInfo;
import hxchart.core.coordinates.CoordinateSystem;
#if haxeui_html5
import js.Browser;
import js.html.Element;
#end

@:composite(AxisBuilder, Layout)
class Axis extends Absolute {
	public var axisCalc:AxisCalc;

	public final TICKLENGTH:Int = 7;
	public final SUBTICKLENGTH:Int = 4;
	public final TICKFONTSIZE:Int = 10;
	public final SUBTICKFONTSIZE:Int = 8;
	/** Color of the gridlines drawn across the plot area (from `ChartTheme`). */
	public var GRIDCOLOR(get, null):Int;
	/** Upper bound (core units) for the auto-grown tick margin. */
	public static inline final MAX_TICK_MARGIN:Float = 25;

	private function get_GRIDCOLOR():Int {
		return ChartTheme.gridColor;
	}

	/**
	 * Called when auto-sizing changed the plot geometry (tick margins grown to
	 * fit the tick labels): trails must re-position against the new plot rect.
	 */
	public var onGeometryChanged:Null<Void->Void>;

	/**
	 * Draw the axis and ticks on the canvas.
	 */
	@:call(Draw) public function drawAxis():Void;

	/**
	 * Color of the axis. Can be set via stylesheet, or by hand.
	 */
	public var axisColor(default, set):Color;

	private function set_axisColor(color:Color) {
		return axisColor = color;
	}

	/**
	 * Axis Style Sheet. This is needed because it is not possible to directly set the styleSheet in the constructor of Axis, as it gets overwritten in the 
	 * composition build step.
	 */
	public var axisStyleSheet(default, set):StyleSheet;

	private function set_axisStyleSheet(styleSheet:StyleSheet) {
		return axisStyleSheet = styleSheet;
	}

	public function new(id:String, axisInfo:Array<AxisInfo>, coordSystem:CoordinateSystem, ?styleSheet:StyleSheet) {
		axisCalc = new AxisCalc(axisInfo, coordSystem);
		axisCalc.positionStartPoint();
		axisCalc.setTicks(false);

		axisColor = ChartTheme.axisColor;
		if (styleSheet != null) {
			axisStyleSheet = styleSheet;
			var rule = styleSheet.findRule(".axis");
			var colorRule = rule.directives.get("background-color");
			if (colorRule != null) {
				axisColor = Color.fromString(colorRule.value.getParameters()[0]);
			}
		}
		super();
		this.id = id;
	}

	override function onResized() {
		// Axis length is fixed by the core coordinate system (see positionStartPoint).
		super.onResized();
	}

	/**
	 * Title margin for each individual axis. 
	 */
	public final titleMargin:Float = 30;
}

@:dox(hide) @:noCompletion
private class Layout extends DefaultLayout {}

@:dox(hide) @:noCompletion
private class Draw extends Behaviour {
	/**
	 * Snaps a coordinate to the pixel grid for crisp 1px strokes (a canvas-2d
	 * stroke at an integer coordinate straddles two physical pixels). Only the
	 * coordinate PERPENDICULAR to the line direction is snapped: pass x for
	 * vertical lines, y for horizontal lines. Other backends draw as-is.
	 */
	static function crisp(v:Float):Float {
		#if haxeui_html5
		return Math.round(v) + 0.5;
		#else
		return v;
		#end
	}

	public override function call(param:Any = null):Variant {
		var axis = cast(_component, Axis);
		var canvas = _component.findComponent(null, Canvas);
		if (canvas == null) {
			return null;
		}

		var coordSystem = {
			zero: new Point(0, 0),
			width: axis.width,
			height: axis.height
		}

		for (i => info in axis.axisCalc.axesInfo) {
			var start = ConvertCoords.convertFromCore(axis.axisCalc.coordSystem, coordSystem, info.start);
			// Gridlines sit under the axis line: draw them first, then restore
			// the axis stroke for the line and ticks.
			drawGridlines(axis, canvas, coordSystem, i, info);
			canvas.componentGraphics.strokeStyle(axis.axisColor);
			var endPoint = ConvertCoords.convertFromCore(axis.axisCalc.coordSystem, coordSystem, info.end);
			// Snap the axis line to the pixel grid: the axis is perfectly
			// horizontal or vertical, so one coordinate is shared by both ends.
			if (Math.abs(start.x - endPoint.x) < 0.01) {
				endPoint.x = start.x = crisp(start.x);
			} else {
				endPoint.y = start.y = crisp(start.y);
			}

			// `showLine: false` strips the axis line but keeps its ticks and
			// labels; `showTicks: false` keeps the line and the labels.
			if (info.showLine != false) {
				canvas.componentGraphics.moveTo(start.x, start.y);
				canvas.componentGraphics.lineTo(endPoint.x, endPoint.y);
			}
			var titlePos = start;
			var titleEnd = endPoint;
			var x = Math.round(Math.abs(start.x - endPoint.x));
			var y = Math.round(Math.abs(start.y - endPoint.y));
			if (info.title != null) {
				var titles = axis.findComponents("axis-title", Label);
				for (title in titles) {
					if (title.text != info.title.text) {
						continue;
					}
					setTitleRotation(title, info.title, info.rotation);
					if (info.title.position != null) {
						var pos = ConvertCoords.convertFromCore(axis.axisCalc.coordSystem, coordSystem, info.title.position);
						title.left = pos.x;
						title.top = pos.y;
						titlePos = new Point(title.left, title.top);
						titleEnd = new Point(title.width, title.height);
						break;
					}

					// Auto-centered placement: center the title over the axis by
					// its measured width/height (the old left-edge-at-center put
					// horizontal titles half a label width to the right).
					final td = title.getTextDisplay();
					title.left = x == 0 ? (start.x - axis.titleMargin) : (x - td.textWidth) / 2;
					title.top = y == 0 ? (start.y + axis.titleMargin) : (y - td.textHeight) / 2;
					titlePos = new Point(title.left, title.top);
					titleEnd = new Point(title.width, title.height);
				}
			}
			if (info.subTitle != null) {
				var titles = axis.findComponents("axis-subtitle", Label);
				for (title in titles) {
					if (title.text != info.subTitle.text) {
						continue;
					}
					setTitleRotation(title, info.subTitle, info.rotation);
					if (info.subTitle.position != null) {
						var pos = ConvertCoords.convertFromCore(axis.axisCalc.coordSystem, coordSystem, info.subTitle.position);
						title.left = pos.x;
						title.top = pos.y;
						break;
					}
					if (info.title == null) {
						title.left = x == 0 ? (start.x - axis.titleMargin) : x / 2;
						title.top = y == 0 ? (start.y + axis.titleMargin) : y / 2;
					} else {
						title.left = x == 0 ? titlePos.x - axis.titleMargin : titlePos.x - titleEnd.x / 2;
						title.top = y == 0 ? titlePos.y + axis.titleMargin : titlePos.y - titleEnd.y / 2;
					}
				}
			}

			if (info.showTicks == false) {
				continue;
			}
			for (tick in axis.axisCalc.ticksPerInfo[i]) {
				if (tick.hidden) {
					continue;
				}
				var tickLength = tick.isSub ? axis.SUBTICKLENGTH : axis.TICKLENGTH;
				var convertedMiddle = ConvertCoords.convertFromCore(axis.axisCalc.coordSystem, coordSystem, tick.middlePos);
				var middlePoint = new hxchart.core.utils.Point(convertedMiddle.x, convertedMiddle.y);
				var start = Trigonometry.positionEndpoint(middlePoint, tick.tickRotation, tickLength / 2);
				var end = Trigonometry.positionEndpoint(middlePoint, tick.tickRotation + 180, tickLength / 2);
				// Tick lines are perpendicular to their axis: snap the shared
				// coordinate so the 1px tick stays crisp.
				if (Math.abs(start.x - end.x) < 0.01) {
					start.x = end.x = crisp(start.x);
				} else {
					start.y = end.y = crisp(start.y);
				}
				canvas.componentGraphics.moveTo(start.x, start.y);
				canvas.componentGraphics.lineTo(end.x, end.y);
			}
		}

		return null;
	}

	/**
	 * Gridlines across the plot area at each major tick of `info`
	 * (`gridlines: false` in the axis spec disables them). The span comes from
	 * the perpendicular PLOT axis' tick span (its start plus near and far tick
	 * margins), matching the trail clipping rect, so the grid never bleeds into
	 * the label gutters. Only the standard orientations (0/90) draw, arbitrary
	 * rotations have no clean perpendicular span. A value axis is skipped: its
	 * rows are the vertical plot axis' rows, so its gridlines would be
	 * duplicates.
	 */
	function drawGridlines(axis:Axis, canvas:Canvas, coordSystem:HaxeUICoords, index:Int, info:AxisInfo):Void {
		if (info.gridlines == false || (info.rotation != 0 && info.rotation != 90)) {
			return;
		}
		if (info.isValueAxis()) {
			return;
		}
		final perp = axis.axisCalc.plotAxisOf(info.rotation == 0 ? 90 : 0);
		if (perp == null || perp.start == null || perp.length == null) {
			return;
		}
		final low = info.rotation == 0 ? perp.start.y + perp.tickMargin : perp.start.x + perp.tickMargin;
		final high = low + perp.tickSpanLength();
		canvas.componentGraphics.strokeStyle(axis.GRIDCOLOR, 1, 1);
		for (tick in axis.axisCalc.ticksPerInfo[index]) {
			if (tick.hidden || tick.isSub) {
				continue;
			}
			if (info.rotation == 0) {
				final top = ConvertCoords.convertFromCore(axis.axisCalc.coordSystem, coordSystem,
					new hxchart.core.utils.Point(tick.middlePos.x, low));
				final bottom = ConvertCoords.convertFromCore(axis.axisCalc.coordSystem, coordSystem,
					new hxchart.core.utils.Point(tick.middlePos.x, high));
				top.x = bottom.x = crisp(top.x);
				canvas.componentGraphics.moveTo(top.x, top.y);
				canvas.componentGraphics.lineTo(bottom.x, bottom.y);
			} else {
				final left = ConvertCoords.convertFromCore(axis.axisCalc.coordSystem, coordSystem,
					new hxchart.core.utils.Point(low, tick.middlePos.y));
				final right = ConvertCoords.convertFromCore(axis.axisCalc.coordSystem, coordSystem,
					new hxchart.core.utils.Point(high, tick.middlePos.y));
				left.y = right.y = crisp(left.y);
				canvas.componentGraphics.moveTo(left.x, left.y);
				canvas.componentGraphics.lineTo(right.x, right.y);
			}
		}
	}

	function setTitleRotation(title:Label, titleInfo:AxisTitle, rotation:Int) {
		var titleRotation = titleInfo.rotation != null ? titleInfo.rotation : rotation;
		#if haxeui_heaps
		title.rotate(titleRotation * Math.PI / 180);
		#elseif haxeui_html5
		title.element.style.transform = "rotate(" + titleRotation + "deg)";
		title.element.style.transformOrigin = "0 0";
		#end
	}
}

private class AxisBuilder extends CompositeBuilder {
	var _axis:Axis;
	var _tickLabelLayer:Absolute;
	var _tickCanvasLayer:Canvas;

	public function new(axis:Axis) {
		super(axis);
		_axis = axis;
		_tickLabelLayer = new Absolute();
		var tickLayer = new Absolute();
		tickLayer.percentWidth = 100;
		tickLayer.percentHeight = 100;
		tickLayer.addClass("axis-label-container");
		var titleLayer = new Absolute();
		titleLayer.percentWidth = 100;
		titleLayer.percentHeight = 100;
		_tickLabelLayer.addComponent(tickLayer);
		_tickLabelLayer.addComponent(titleLayer);
		for (info in _axis.axisCalc.axesInfo) {
			if (info.title != null) {
				var title = new Label();
				title.text = info.title.text;
				title.addClass("axis-title");
				titleLayer.addComponent(title);
			}
			if (info.subTitle != null) {
				var title = new Label();
				title.text = info.subTitle.text;
				title.addClass("axis-subtitle");
				titleLayer.addComponent(title);
			}
		}
		_tickCanvasLayer = new Canvas();
		_tickCanvasLayer.percentWidth = 100;
		_tickLabelLayer.percentWidth = 100;
		_tickCanvasLayer.percentHeight = 100;
		_tickLabelLayer.percentHeight = 100;
		_axis.addComponent(_tickCanvasLayer);
		_axis.addComponent(_tickLabelLayer);
		setStyleSheet();
	}

	function addTicksToLayer() {
		for (i => info in _axis.axisCalc.axesInfo) {
			for (tick in _axis.axisCalc.ticksPerInfo[i]) {
				var label = new Label();
				label.text = tick.text;
				// Styleable from a chart stylesheet (color/font), without
				// touching the per-tick fontSize set in positionTickLabel.
				label.addClass("axis-tick-label");
				_tickLabelLayer.childComponents[0].addComponent(label);
			}
		}
	}

	override function validateComponentData() {
		_tickCanvasLayer.componentGraphics.clear();
		if (_axis.axisCalc.firstGen) {
			addTicksToLayer();
			_axis.axisCalc.firstGen = false;
		}
		positionAllTickLabels();
		adjustTickMargins();
		_axis.drawAxis();
	}

	override function validateComponentLayout():Bool {
		_tickCanvasLayer.componentGraphics.clear();
		positionAllTickLabels();
		adjustTickMargins();
		_axis.drawAxis();
		return super.validateComponentLayout();
	}

	/**
	 * Positions every tick label once, in the flat order the labels were added
	 * (ticks of the first axis info, then the second). For the standard
	 * orientations, dense or wide labels that would collide with the previous
	 * shown label are skipped — the tick mark and its gridline stay, only the
	 * text is hidden, so categorical axes with many categories no longer
	 * smudge. The comparison is direction-agnostic: horizontal labels run left
	 * to right, vertical labels run bottom to top, and a label fits whenever it
	 * lies clear of the previous shown one on either side.
	 */
	function positionAllTickLabels(refreshTicks:Bool = true):Void {
		if (refreshTicks) {
			// A runtime format switch (`tickFormat`) rewrites `tick.text`: run
			// the tick calculation before positioning so the drawn labels follow
			// on this pass instead of only after the next rebuild.
			_axis.axisCalc.setTicks(false);
		}
		final coordSystem = {
			zero: new Point(0, 0),
			width: _axis.width,
			height: _axis.height
		}
		var index = 0;
		for (i => info in _axis.axisCalc.axesInfo) {
			final horizontal = info.rotation == 0; // labels extend horizontally; vertical labels stack in height
			final overlapSafe = info.rotation == 0 || info.rotation == 90;
			var lastShownStart:Null<Float> = null;
			var lastShownEnd:Null<Float> = null;
			for (tick in _axis.axisCalc.ticksPerInfo[i]) {
				final label = cast(_tickLabelLayer.childComponents[0].childComponents[index], Label);
				// A `tickFormat` switch rewrites `tick.text`; refresh the drawn
				// text every pass so the axis follows without a rebuild. The
				// display is updated synchronously too: `adjustTickMargins`
				// measures it in this same pass, and a label whose data has not
				// validated yet would still report the old width.
				if (label.text != tick.text) {
					label.text = tick.text;
					label.getTextDisplay().text = tick.text;
				}
				positionTickLabel(tick, label, coordSystem);
				index++;
				if (!overlapSafe) {
					continue;
				}
				// Skip a label that would overlap the previous shown one
				// (8px gap); the tick mark and gridline remain.
				final display = label.getTextDisplay();
				final start = horizontal ? label.left : label.top;
				final end = start + (horizontal ? display.textWidth : display.textHeight);
				final clear = lastShownStart == null || start >= lastShownEnd + 8 || end <= lastShownStart - 8;
				final shown = !tick.hidden && clear;
				label.hidden = tick.hidden || !shown;
				if (shown) {
					lastShownStart = start;
					lastShownEnd = end;
				}
			}
		}
	}

	/**
	 * Auto-sized label gutters. A plot axis' labels need the band between the
	 * plot edge and its line; the value axis' labels sit east of the plot's
	 * right edge and grow the horizontal axis' `endMargin` instead. Only grows,
	 * never past `MAX_TICK_MARGIN` (a transient mis-measurement on a
	 * not-yet-sized component must not permanently corrupt the layout), and
	 * skips components that are not meaningfully sized yet. When a margin
	 * changed, the core geometry (axis start points, zero point, tick
	 * positions) is recomputed here and `onGeometryChanged` schedules the trail
	 * re-positioning.
	 */
	function adjustTickMargins():Bool {
		if (_axis.width < 40 || _axis.height < 40) {
			return false;
		}
		final infos = _axis.axisCalc.axesInfo;
		if (_axis.axisCalc.zeroPoint == null) {
			return false;
		}
		// Role-based: the plot pair drives the symmetric gutters and the
		// gridline spans; a value axis only drives the right inset.
		final plotX = _axis.axisCalc.plotAxisOf(0);
		final plotY = _axis.axisCalc.plotAxisOf(90);
		if (plotX == null || plotY == null) {
			return false;
		}
		var changed = false;
		var index = 0;
		for (i => info in infos) {
			final labelSizes = info.rotation == 90; // labels hang sideways: width matters
			var maxSize = 0.0;
			for (tick in _axis.axisCalc.ticksPerInfo[i]) {
				final label = cast(_tickLabelLayer.childComponents[0].childComponents[index], Label);
				index++;
				if (label == null || tick.hidden || tick.isSub) {
					continue;
				}
				final display = label.getTextDisplay();
				maxSize = Math.max(maxSize, labelSizes ? display.textWidth : display.textHeight);
			}
			if (maxSize <= 0) {
				continue;
			}
			// A label needs half the tick, the gap, its size and a little
			// padding. The margin is capped so a bad measurement can never
			// cramp the plot.
			final neededPx = _axis.TICKLENGTH / 2 + 8 + maxSize + 4;
			if (info.isValueAxis()) {
				// The band between plot and canvas right edge holds these
				// labels; it grows the horizontal axis' far inset.
				final neededCore = Math.min(neededPx / _axis.width * 100, Axis.MAX_TICK_MARGIN);
				final current = plotX.endMargin != null ? plotX.endMargin : plotX.tickMargin;
				if (current < neededCore - 0.25) {
					plotX.endMargin = neededCore;
					changed = true;
				}
				continue;
			}
			// A plot axis' label band is the perpendicular plot axis'
			// zero-crossing offset (its `tickMargin` when zero clamps there).
			final other = info.rotation == 0 ? plotY : plotX;
			if (other.start == null || other.length == null) {
				continue;
			}
			final otherVertical = other.rotation == 90;
			final zero = otherVertical ? _axis.axisCalc.zeroPoint.y : _axis.axisCalc.zeroPoint.x;
			final neededCore = Math.min(neededPx / (otherVertical ? _axis.height : _axis.width) * 100, Axis.MAX_TICK_MARGIN);
			if (zero < neededCore - 0.25 && other.tickMargin < neededCore) {
				other.tickMargin = neededCore;
				changed = true;
			}
		}
		if (changed) {
			_axis.axisCalc.positionStartPoint();
			_axis.axisCalc.setTicks(false);
			positionAllTickLabels(false);
			if (_axis.onGeometryChanged != null) {
				_axis.onGeometryChanged();
			}
		}
		return changed;
	}

	function setStyleSheet() {
		if (_axis.axisStyleSheet != null) {
			_axis.styleSheet = _axis.axisStyleSheet;
			return;
		}
		_axis.styleSheet = new StyleSheet();
		_axis.styleSheet.addRule(new RuleElement(".axis-title", [
			new Directive("text-align", VString("center")),
			new Directive("font-size", VDimension(PX(17))),
			new Directive("color", VColor(ChartTheme.textColor))
		]));
		_axis.styleSheet.addRule(new RuleElement(".axis-subtitle", [
			new Directive("text-align", VString("center")),
			new Directive("font-size", VDimension(PX(15))),
			new Directive("color", VColor(ChartTheme.textColor))
		]));
		_axis.styleSheet.addRule(new RuleElement(".axis-tick-label", [
			new Directive("color", VColor(ChartTheme.textColor))
		]));
	}

	function positionTickLabel(_tick:Tick, _label:Label, coordSystem:HaxeUICoords) {
		var is_sub = _tick.isSub;
		var tickLength = is_sub ? _axis.SUBTICKLENGTH : _axis.TICKLENGTH;
		var tickFontsize = is_sub ? _axis.SUBTICKFONTSIZE : _axis.TICKFONTSIZE;
		var labelDistance = 8;

		var convertedMiddle = ConvertCoords.convertFromCore(_axis.axisCalc.coordSystem, coordSystem, _tick.middlePos);
		var middlePoint = new hxchart.core.utils.Point(convertedMiddle.x, convertedMiddle.y);

		_label.customStyle.fontSize = tickFontsize;
		// Center on the measured text, not the component width: a fresh label
		// reports width 0 until its own layout ran, which pushed every label
		// half a width to the right on the first paint.
		final textDisplay = _label.getTextDisplay();
		final labelWidth = textDisplay.textWidth;
		final labelHeight = textDisplay.textHeight;
		switch (_tick.labelPosition) {
			case S:
				var labelPoint = Trigonometry.positionEndpoint(middlePoint, 90, tickLength / 2 + labelDistance);
				_label.left = labelPoint.x - labelWidth / 2;
				_label.top = labelPoint.y - labelHeight / 2;
			case N:
				var labelPoint = Trigonometry.positionEndpoint(middlePoint, 270, tickLength / 2 + labelDistance);
				_label.left = labelPoint.x - labelWidth / 2;
				_label.top = labelPoint.y + labelHeight;
			case E:
				var labelPoint = Trigonometry.positionEndpoint(middlePoint, 0, tickLength / 2 + labelDistance);
				// East labels start at the tick end and extend away from the
				// plot (the value axis' right gutter).
				_label.left = labelPoint.x;
				_label.top = labelPoint.y - labelHeight / 2;
			case W:
				var labelPoint = Trigonometry.positionEndpoint(middlePoint, 180, tickLength / 2 + labelDistance);
				_label.left = labelPoint.x - labelWidth / 2;
				_label.top = labelPoint.y - labelHeight / 2;
			case NE:
				var labelPoint = Trigonometry.positionEndpoint(middlePoint, 90, tickLength / 2 + labelDistance);
				_label.left = labelPoint.x + labelWidth / 2;
				_label.top = labelPoint.y + labelHeight;
			case NW:
				var labelPoint = Trigonometry.positionEndpoint(middlePoint, 90, tickLength / 2 + labelDistance);
				_label.left = labelPoint.x - labelWidth;
				_label.top = labelPoint.y + labelHeight;
			case SE:
				var labelPoint = Trigonometry.positionEndpoint(middlePoint, 270, tickLength / 2 + labelDistance);
				_label.left = labelPoint.x + labelWidth / 2;
				_label.top = labelPoint.y - labelHeight / 2;
			case SW:
				var labelPoint = Trigonometry.positionEndpoint(middlePoint, 270, tickLength / 2 + labelDistance);
				_label.left = labelPoint.x - labelWidth;
				_label.top = labelPoint.y - labelHeight / 2;
		}
		_label.hidden = _tick.hidden;
	}
}
