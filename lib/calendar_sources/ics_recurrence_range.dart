part of 'ics_occurrence_expander.dart';

class _FutureRange {
  const _FutureRange({
    required this.anchor,
    required this.event,
    required this.shift,
    required this.length,
  });

  final DateTime anchor;
  final IcsEvent event;
  final Duration shift;
  final _EventLength? length;
}

bool _sameClock(IcsDateTime first, IcsDateTime second) =>
    first.kind == second.kind && first.timeZoneId == second.timeZoneId;

_FutureRange? _rangeAt(List<_FutureRange> ranges, DateTime scheduled) {
  var low = 0;
  var high = ranges.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (ranges[mid].anchor.isAfter(scheduled)) {
      high = mid;
    } else {
      low = mid + 1;
    }
  }
  return low == 0 ? null : ranges[low - 1];
}

(Duration, Duration) _rangeSearchBounds(
  List<_FutureRange> ranges,
  _EventLength originalLength,
) {
  Duration span(_EventLength length) =>
      length.exact + Duration(days: length.days);
  var lead = span(originalLength);
  var minimumShift = Duration.zero;
  for (final range in ranges) {
    final length = range.length;
    if (length == null) continue;
    final leadInThisRange = range.shift + span(length);
    if (leadInThisRange > lead) lead = leadInThisRange;
    if (range.shift < minimumShift) minimumShift = range.shift;
  }
  return (lead + const Duration(days: 2), minimumShift);
}
