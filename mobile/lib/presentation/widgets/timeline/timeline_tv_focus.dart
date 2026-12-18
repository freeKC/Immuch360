// What the timeline of a TV looks for when the remote moves it between the grid, the months and the years: the tile of
// an asset, the block of a month, the cell of a month in its year, the header of a year. Each carries a focus node of
// its own kind, so that the item the focus was on finds its place on the next level, and back.

import 'package:flutter/widgets.dart';
import 'package:immich_mobile/presentation/widgets/timeline/overview/timeline_anchor.dart';

/// The focus node of a tile of the grid, with the index of its asset in the timeline
class TimelineTileFocusNode extends FocusNode {
  TimelineTileFocusNode() : super(debugLabel: 'Timeline tile');

  /// The asset of the tile, kept up to date as the tile is built for another one
  int assetIndex = -1;
}

/// The focus node of a chip All, Months or Years above the timeline of a TV. A page that opens is never given one while
/// it has another item to give: the first photo keeps the focus a page opened on before the chips came, and Up from the
/// first row reaches them (see focusFirstItemIfNone in routing/app_navigation_observer.dart)
class TimelineLevelChipFocusNode extends FocusNode {
  TimelineLevelChipFocusNode(String level) : super(debugLabel: 'Timeline level $level');
}

/// The focus node of a block of the months, of a cell or of the header of a year: the month or the year it opens
class OverviewFocusNode extends FocusNode {
  OverviewFocusNode(this.anchor) : super(debugLabel: 'Overview $anchor');

  TimelineAnchor anchor;
}

/// Owns an [OverviewFocusNode] for [anchor] and hands it to [builder]
class OverviewFocusTarget extends StatefulWidget {
  const OverviewFocusTarget({super.key, required this.anchor, required this.builder});

  final TimelineAnchor anchor;
  final Widget Function(BuildContext context, OverviewFocusNode node) builder;

  @override
  State<OverviewFocusTarget> createState() => _OverviewFocusTargetState();
}

class _OverviewFocusTargetState extends State<OverviewFocusTarget> {
  late final _node = OverviewFocusNode(widget.anchor);

  @override
  void didUpdateWidget(covariant OverviewFocusTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _node.anchor = widget.anchor;
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _node);
}
