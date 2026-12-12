# hxchart-haxeui

## 0.1.0

### Minor changes

- Add new trail type `voteBar`: aggregate (value, category) pairs per category and label each horizontal bar on a right-edge value axis.

### Patch changes

- Share the legend-toggle lookup across the trail renderers: bar, line, scatter, pie and geo now call `HiddenGroups.isHidden` instead of keeping their own copy of the rule.
