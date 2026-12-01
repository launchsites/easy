part of 'main.dart';

extension _WorkspaceCalendarAgenda on _WorkspaceState {
  ({Set<CalendarIdentity> apple, Set<CalendarIdentity> imports, bool local})
  _agendaSources(FocusMode? mode) {
    final visible = _calendarPreferences?.calendarsFor(mode?.id);
    return (
      apple: _allows(EasyFeature.externalCalendars)
          ? visible?.where(_isAppleCalendar).toSet() ?? const {}
          : const {},
      imports:
          visible
              ?.where((id) => id.accountId == workspaceIcsAccountId)
              .toSet() ??
          const {},
      local:
          visible?.any((id) => id.accountId == _localCalendarAccount) ??
          (_expandCategoryScope(mode)?.isNotEmpty ?? true),
    );
  }

  CalendarAgendaCoverage _calendarAgendaCoverage(FocusMode? mode) {
    final first = _calendarDate;
    final last = calendarAgendaLastDay(first);
    final sources = _agendaSources(mode);
    bool covers(bool Function(DateTime) has) => has(first) && has(last);
    final recurrence = _data.sections[_recurringEventsKey];
    final useRecurrences = sources.local && _eventSeries.isNotEmpty;
    if ((_data.sections[_calendarPreferencesKey] != null &&
            _calendarPreferences == null) ||
        (sources.local &&
            recurrence != null &&
            (recurrence is! List ||
                recurrence.length != _eventSeries.length)) ||
        (sources.imports.isNotEmpty &&
            (_icsFeed.problem != null ||
                sources.imports.any(
                  (id) =>
                      !_selectedIcsCalendars.any((row) => row.identity == id),
                ))) ||
        (useRecurrences && _internalFeed.problem != null) ||
        (sources.apple.isNotEmpty && _appleFeed.problem != null)) {
      return CalendarAgendaCoverage.incomplete;
    }
    if ((useRecurrences && !covers(_internalFeed.covers)) ||
        (sources.imports.isNotEmpty && !covers(_icsFeed.covers)) ||
        (sources.apple.isNotEmpty &&
            (_appleFeed.loading ||
                !_appleFeed.hasVerifiedAccess ||
                !covers(_appleFeed.covers)))) {
      return CalendarAgendaCoverage.loading;
    }
    if (sources.apple.isNotEmpty &&
        (!_appleFeed.hasCurrentCoverage ||
            sources.apple.any(
              (id) => _appleFeed.sources[id]?.canRead != true,
            ))) {
      return CalendarAgendaCoverage.incomplete;
    }
    return CalendarAgendaCoverage.complete;
  }

  void _loadCalendarAgenda(FocusMode? mode) {
    final first = _calendarDate;
    final last = calendarAgendaLastDay(first);
    final sources = _agendaSources(mode);
    DateTime? missingEdge(bool Function(DateTime) covers) => !covers(first)
        ? first
        : !covers(last)
        ? last
        : null;
    if (sources.apple.isNotEmpty) {
      final problem = _appleFeed.problem;
      final day = missingEdge(_appleFeed.covers);
      if (day != null || problem != null) {
        unawaited(
          _refreshExternalCalendars(day: day ?? first, force: problem != null),
        );
      }
    }
    if (missingEdge(_icsFeed.covers) case final day?
        when sources.imports.isNotEmpty) {
      unawaited(_icsFeed.refresh(day: day, sources: _selectedIcsCalendars));
    }
    if (missingEdge(_internalFeed.covers) case final day?
        when sources.local && _eventSeries.isNotEmpty) {
      unawaited(_internalFeed.refresh(day: day, sources: _eventSeries));
    }
  }
}
