part of 'calendar_page.dart';

extension _CalendarOverlapLayout on _CalendarPageState {
  Iterable<Widget> _visibleTimelinePlacements(
    BuildContext context,
    _CalendarColors colors, {
    required List<_TimelinePlacement> placements,
    required _DayAxis axis,
    required _TimelineRuler ruler,
    required double width,
    required bool compact,
    required double tileInset,
    required double topInset,
    required _TimelineHit? Function(Offset)? hit,
  }) sync* {
    final minimumLaneWidth = (compact ? 40.0 : 48.0) + 2 * tileInset;
    final minimumSummaryWidth = (compact ? 32.0 : 48.0) + 2 * tileInset;
    final laneLimit = math.max(1, width ~/ minimumLaneWidth);
    var start = 0;
    while (start < placements.length) {
      final first = placements[start];
      final groupStart = start;
      final groupEnd = first.groupEndIndex;
      final needsSummary = first.lanes > laneLimit;
      final visibleLanes = needsSummary
          ? math.max(0, (width - minimumSummaryWidth) ~/ minimumLaneWidth)
          : first.lanes;
      final summaryWidth = needsSummary
          ? (visibleLanes == 0 ? width : minimumSummaryWidth)
          : 0.0;
      final visibleWidth = width - summaryWidth;
      final laneWidth = visibleWidth / math.max(1, visibleLanes);
      final tileWidth = math.max(0.0, laneWidth - 2 * tileInset);
      int? firstHidden;
      var lastHidden = 0;
      var hidden = 0;
      for (var index = groupStart; index < groupEnd; index++) {
        final placement = placements[index];
        if (placement.lane >= visibleLanes) {
          firstHidden ??= placement.start;
          lastHidden = math.max(lastHidden, placement.end);
          hidden++;
          continue;
        }
        yield Positioned(
          left: tileInset + placement.lane * laneWidth,
          width: tileWidth,
          top: ruler.offset(placement.start) + topInset,
          height:
              ruler.offset(placement.end) -
              ruler.offset(placement.start) -
              topInset * 2,
          child: _savedTimelineEvent(
            context,
            colors,
            placement,
            axis: axis,
            hit: hit,
            compact: compact,
          ),
        );
      }
      if (firstHidden != null) {
        final top = ruler.offset(firstHidden) + topInset;
        final height = ruler.offset(lastHidden) - top - topInset;
        void open() => _openDateNavigator(
          MediaQuery.sizeOf(context).width < 720,
          1,
          groupDate: axis.date,
          groupEventIds: {
            for (final row in placements.getRange(groupStart, groupEnd))
              row.event.id,
          },
        );
        yield Positioned(
          left: tileInset + visibleWidth,
          width: math.max(0.0, summaryWidth - 2 * tileInset),
          top: top,
          height: math.min(50.0, height),
          child: _CalendarGroupSummary(
            key: ValueKey(('calendar-overlap', axis.date, first.event.id)),
            colors: colors,
            hidden: hidden,
            total: groupEnd - groupStart,
            onOpen: open,
          ),
        );
      }
      start = groupEnd;
    }
  }
}

class _CalendarGroupSummary extends StatelessWidget {
  const _CalendarGroupSummary({
    required this.colors,
    required this.hidden,
    required this.total,
    required this.onOpen,
    this.itemLabel = 'overlapping events',
    super.key,
  });

  final _CalendarColors colors;
  final int hidden;
  final int total;
  final VoidCallback onOpen;
  final String itemLabel;

  @override
  Widget build(BuildContext context) {
    final count = MaterialLocalizations.of(context).formatDecimal(total);
    final label = 'Browse $count $itemLabel';
    const radius = BorderRadius.all(Radius.circular(6));
    return Semantics(
      button: true,
      label: label,
      onTap: onOpen,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Material(
          color: colors.scheme.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: colors.line),
            borderRadius: radius,
          ),
          child: InkWell(
            onTap: onOpen,
            borderRadius: radius,
            child: Center(
              child: Text(
                hidden > 99 ? '99+' : '+$hidden',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
