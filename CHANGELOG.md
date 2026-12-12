# hxchart-haxeui

## 0.2.0

### Major changes

- Move `ChartTheme` into `hxchart-core` as `hxchart.core.styling.ChartTheme` and delete the backend-local copy in the haxeui `colors` package. Breaking import change: every consumer of the old import path must point at the core one, which now themes both backends from a single place.

## 0.1.0

### Minor changes

- Add new trail type `voteBar`: aggregate (value, category) pairs per category and label each horizontal bar on a right-edge value axis.

### Patch changes

- Share the legend-toggle lookup across the trail renderers: bar, line, scatter, pie and geo now call `HiddenGroups.isHidden` instead of keeping their own copy of the rule.
