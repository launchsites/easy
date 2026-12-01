import 'dart:async';

/// Follows the local civil day without polling. Starting again after a pause
/// observes the latest day before scheduling the next boundary.
class WorkspaceDayBoundary {
  WorkspaceDayBoundary({required this.onDateChanged, DateTime Function()? now})
    : _now = now ?? DateTime.now {
    _day = _localDate(_now());
  }

  final void Function() onDateChanged;
  final DateTime Function() _now;
  late DateTime _day;
  Timer? _timer;

  void start() {
    _timer?.cancel();
    final now = _now();
    final day = _localDate(now);
    final previous = _day;
    _day = day;
    final nextDay = DateTime(day.year, day.month, day.day + 1);
    _timer = Timer(nextDay.difference(now), start);
    if (previous != day) onDateChanged();
  }

  void pause() {
    _timer?.cancel();
    _timer = null;
  }
}

DateTime _localDate(DateTime date) {
  final local = date.toLocal();
  return DateTime(local.year, local.month, local.day);
}
