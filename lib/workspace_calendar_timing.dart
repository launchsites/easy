part of 'main.dart';

extension _WorkspaceCalendarTiming on _WorkspaceState {
  bool _currentTimedEvent(CalendarEvent original) =>
      original.canAdjustTime &&
      !_eventSeriesIds.contains(original.id) &&
      identical(
        _data.events.where((event) => event.id == original.id).firstOrNull,
        original,
      );

  Future<void> _editTimedCalendarEvent(
    CalendarEvent original,
    DateTimeRange? proposal,
  ) async {
    if (!_currentTimedEvent(original)) {
      _inform('This event changed. Open it again to review its time.');
      return;
    }
    final draft = proposal == null ? original : original.withTiming(proposal);
    final result = await _showEditor(
      RecordEditor(
        date: draft.start.toLocal(),
        kind: RecordKind.event,
        event: draft,
      ),
    );
    if (!mounted || result is! CalendarEvent) return;
    if (!_currentTimedEvent(original) || result.id != original.id) {
      _inform('This event changed. Open it again to review its time.');
      return;
    }
    final workspace = _data;
    try {
      await _commitReviewedData(
        workspace,
        workspace.copyWith(
          events: _upsert(workspace.events, result, (event) => event.id),
        ),
      );
      if (mounted && identical(_inspected, original)) {
        _setWorkspaceState(() => _inspected = result);
      }
    } on Object {
      if (mounted) {
        _inform(
          'The event could not be saved. Review its current time and try again.',
        );
      }
    }
  }
}
