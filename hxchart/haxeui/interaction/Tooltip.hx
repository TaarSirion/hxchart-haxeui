package hxchart.haxeui.interaction;

import haxe.ui.containers.Box;
import haxe.ui.containers.VBox;
import haxe.ui.components.Label;
import haxe.ui.core.Component;
import haxe.ui.styles.StyleSheet;
import haxe.ui.styles.elements.Directive;
import haxe.ui.styles.elements.RuleElement;
import hxchart.haxeui.colors.ChartTheme;

/**
 * Shared hover tooltip of a chart (extracted from the old per-trail hover box).
 * Positioned in chart-body local coordinates, clamped to stay inside the body.
 */
class Tooltip extends Box {
	public function new() {
		super();
		hidden = true;
		addClass("default-hover-box");
		styleSheet = new StyleSheet();
		styleSheet.addRule(new RuleElement(".default-hover-box", [
			new Directive("border-size", VDimension(PX(1))),
			new Directive("border-color", VColor(ChartTheme.panelBorder)),
			new Directive("border-style", VString("solid")),
			new Directive("background-color", VColor(ChartTheme.panelBackground)),
			new Directive("padding", VDimension(PX(10))),
			// The tooltip must never become a mouse target: all pointer events
			// pass through to the chart content below it, so it can neither
			// block nor freeze the hover logic.
			new Directive("pointer-events", VString("none"))
		]));
		styleSheet.addRule(new RuleElement(".default-hover-text", [new Directive("color", VColor(ChartTheme.textColor))]));
	}

	/** Replaces the tooltip content. */
	public function setContent(content:Component):Void {
		removeAllComponents();
		addComponent(content);
	}

	/**
	 * Shows the tooltip anchored at (x, y) in chart-body local coordinates.
	 * Clamped so the box stays fully visible.
	 */
	public function showAt(x:Float, y:Float):Void {
		// Trail canvases are appended to the same parent and paint over this
		// tooltip; moving it to the end of the child order keeps it on top of
		// the chart content. Only done when it is not already last, so the DOM
		// stays stable while the pointer moves (re-appending an element under
		// the cursor would fire mouseover and freeze the tooltip). The parent
		// is captured first: removeComponent clears parentComponent.
		final parent = parentComponent;
		if (parent != null) {
			final siblings = parent.childComponents;
			if (siblings == null || siblings.length == 0 || siblings[siblings.length - 1] != this) {
				parent.removeComponent(this, false);
				parent.addComponent(this);
			}
		}
		left = x + 4;
		top = y + 4;
		hidden = false;
		if (parentComponent == null) {
			return;
		}
		if ((left + width) >= parentComponent.width) {
			left = parentComponent.width - (width + 10);
		}
		if (left <= 0) {
			left = 10;
		}
		if (top <= 0) {
			top = 10;
		}
		if ((top + height) >= parentComponent.height) {
			top = parentComponent.height - (height + 10);
		}
	}

	/**
	 * The default tooltip content: x/y values and — when a group name is
	 * given — the group name. `group` can be null to omit the row entirely
	 * (single trail without meaningful grouping).
	 */
	public static function defaultContent(xValue:String, yValue:String, ?group:String):Component {
		final container = new VBox();
		final xLabel = new Label();
		xLabel.text = "X: " + xValue;
		xLabel.addClass("default-hover-text");
		final yLabel = new Label();
		yLabel.text = "Y: " + yValue;
		yLabel.addClass("default-hover-text");
		container.addComponent(xLabel);
		container.addComponent(yLabel);
		if (group != null && group != "") {
			final groupLabel = new Label();
			groupLabel.text = "Group: " + group;
			groupLabel.addClass("default-hover-text");
			container.addComponent(groupLabel);
		}
		return container;
	}
}