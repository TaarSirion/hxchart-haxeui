package hxchart.haxeui.trails;

import hxchart.core.styling.TrailStyle;

/**
 * Legend-toggle lookup for the trail renderers: a group is hidden when its
 * name sits in the chart's `hiddenGroups` map.
 */
class HiddenGroups {
	/** Whether `groupIndex` was toggled off through the legend. */
	public static function isHidden(hiddenGroups:Map<String, Bool>, style:TrailStyle, groupIndex:Int):Bool {
		if (hiddenGroups == null || !hiddenGroups.keys().hasNext()) {
			return false;
		}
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
