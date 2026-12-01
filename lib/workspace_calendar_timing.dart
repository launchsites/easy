part of 'main.dart';

extension _WorkspaceCalendarTiming on _WorkspaceState {
  List<Object?> _storedEventSeries(Map<String, Object?> document) =>
      document[_recurringEventsKey] as List<Object?>? ?? const [];

  bool _isCurrentEventSeries(InternalRecurringEvent series) {
    final current = _eventSeries
        .where((item) => item.id == series.id)
        .firstOrNull;
    // Native occurrence expansion returns a copy from another isolate.
    return current != null &&
        current.revision == series.revision &&
        jsonEncode(current.toJson()) == jsonEncode(series.toJson());
  }

  Future<CalendarEditResult> _saveReviewedOccurrence(
    InternalWorkspaceEvent row,
    String originalSeriesJson,
    InternalOccurrenceScope scope,
    CalendarEvent draft,
  ) async {
    if (_reviewSaving) await _pendingSave;
    if (!mounted || _reviewSaving) {
      return const CalendarEditResult.failed(
        'Another change is being saved. Try again in a moment.',
      );
    }
    _setWorkspaceState(() => _reviewSaving = true);
    final operation = _pendingSave.then((_) async {
      var written = false;
      try {
        if (!mounted || !_hasDurableLocalState) {
          return const CalendarEditResult.failed(
            'Another change in this window has not saved. Your edits are still here.',
          );
        }
        final store = _store!;
        for (var attempt = 0; attempt < 3; attempt++) {
          final head = await store.read();
          if (!mounted) {
            return const CalendarEditResult.failed('The editor is closed.');
          }
          final localHead = head.revision == _persistedRevision;
          final document =
              jsonDecode(head.snapshot.workspaceJson) as Map<String, Object?>;
          final entries = _storedEventSeries(document);
          final index = entries.indexWhere(
            (value) => value is Map && value['id'] == row.series.id,
          );
          // The chosen scope may affect more than the visible occurrence.
          if (index == -1 || jsonEncode(entries[index]) != originalSeriesJson) {
            if (!localHead) await _loadRevision(head);
            return CalendarEditResult.failed(
              index == -1
                  ? 'This repeating event is no longer available. Your edits are still here.'
                  : 'This repeating event changed since you opened it. Your edits are still here.',
            );
          }
          final changed = row.series.edit(
            row.occurrence,
            scope: scope,
            event: adaptSeriesDraft(draft, original: row),
          );
          final updatedEntries = List.of(entries);
          updatedEntries[index] = {
            ...entries[index] as Map<String, Object?>,
            ...changed.toJson(),
          };
          document[_recurringEventsKey] = updatedEntries;
          final WorkspaceRevision revision;
          try {
            revision = await store.save(
              WorkspaceMutation.workspace(jsonEncode(document)),
              expectedRevision: head.revision,
            );
          } on WorkspaceRevisionConflict {
            continue;
          }
          written = true;
          if (mounted && localHead) {
            final updated = _data.withSection(
              _recurringEventsKey,
              updatedEntries,
            );
            _setWorkspaceState(() {
              _persistedRevision = revision.revision;
              _savedWorkspace = updated;
              _assignData(updated);
              _assignEventSeries(
                _upsert(_eventSeries, changed, (item) => item.id),
              );
              if (_inspected is CalendarEvent) _inspected = null;
            });
            _refreshCalendarViews();
            _queueReminderSync(updated);
            _queueAutomationCalendarCheck();
            _queueTodayFit();
          } else if (mounted) {
            await _loadRevision(revision);
          }
          return const CalendarEditResult.saved();
        }
        return const CalendarEditResult.failed(
          'The workspace changed while saving. Try again.',
        );
      } on Object {
        if (written) {
          if (mounted) _inform('Event saved. Reopen Easy to refresh the view.');
          return const CalendarEditResult.saved();
        }
        return const CalendarEditResult.failed(
          'The repeating event could not be saved. Your edits are still here.',
        );
      } finally {
        if (mounted) _setWorkspaceState(() => _reviewSaving = false);
      }
    });
    _pendingSave = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  bool _isLocalCalendarEdit(CalendarEvent event) =>
      !event.isReadOnly &&
      event.plannedTaskId == null &&
      event.recurringSeriesId == null;

  Future<void> _editTimedCalendarEvent(
    CalendarEvent original,
    DateTimeRange? proposal,
  ) async {
    if (!original.canAdjustTime) return;
    await _editLocalCalendarEvent(original, proposal: proposal);
  }

  Future<void> _editLocalCalendarEvent(
    CalendarEvent original, {
    DateTimeRange? proposal,
  }) async {
    final current = _data.events.where((event) => event.id == original.id);
    if (!_isLocalCalendarEdit(original) ||
        _eventSeriesIds.contains(original.id) ||
        !identical(current.firstOrNull, original)) {
      _inform('This event changed. Open it again to review its time.');
      return;
    }
    final initial = proposal == null ? original : original.withTiming(proposal);
    await _showEditor(
      RecordEditor(
        date: initial.start.toLocal(),
        kind: RecordKind.event,
        event: initial,
        saveCalendarEdit: (draft, reviewed) =>
            _saveLocalCalendarEdit(original, draft, reviewed),
      ),
      allowImplicitDismissal: false,
    );
  }

  Future<CalendarEditResult> _saveLocalCalendarEdit(
    CalendarEvent original,
    CalendarEvent draft,
    CalendarEditConflict? reviewed,
  ) async {
    if (_reviewSaving) await _pendingSave;
    if (!mounted || _reviewSaving) {
      return const CalendarEditResult.failed(
        'Another change is being saved. Try again in a moment.',
      );
    }
    _setWorkspaceState(() => _reviewSaving = true);
    final operation = _pendingSave.then((_) async {
      var written = false;
      try {
        if (!mounted ||
            !identical(_data, _savedWorkspace) ||
            !identical(_gymSessions, _savedGymSessions) ||
            !identical(_workoutPlans, _savedWorkoutPlans)) {
          return const CalendarEditResult.failed(
            'Another change in this window has not saved. Your edits are still here.',
          );
        }
        final store = _store!;
        for (var attempt = 0; attempt < 3; attempt++) {
          final head = await store.read();
          if (!mounted) {
            return const CalendarEditResult.failed('The editor is closed.');
          }
          final localHead = head.revision == _persistedRevision;
          final workspace = localHead
              ? _savedWorkspace!
              : WorkspaceData.decode(head.snapshot.workspaceJson);
          final current = workspace.events
              .where((event) => event.id == original.id)
              .firstOrNull;
          if (current == null) {
            return const CalendarEditResult.failed(
              'This event was removed. Your edits are still here.',
            );
          }
          final repeats = localHead
              ? _eventSeriesIds.contains(original.id)
              : readInternalSeries(workspace.sections[_recurringEventsKey])
                    .any((series) => series.id == original.id);
          if (repeats || !_isLocalCalendarEdit(current)) {
            return const CalendarEditResult.failed(
              'This event changed how it is scheduled. Your edits are still here.',
            );
          }
          final patch = CalendarEditPatch(
            original: original,
            draft: draft,
            saved: current,
            reviewed: reviewed,
          );
          if (patch.conflicts.isNotEmpty) {
            return CalendarEditResult.conflict(
              CalendarEditConflict(current, patch.conflicts),
            );
          }
          if (!patch.hasChanges) {
            if (!localHead) {
              await _refreshCalendarEditWorkspace(head, current.id);
            }
            return const CalendarEditResult.saved();
          }

          final document =
              jsonDecode(head.snapshot.workspaceJson) as Map<String, Object?>;
          final events = List<Object?>.of(document['events'] as List);
          final index = events.indexWhere(
            (item) => item is Map && item['id'] == current.id,
          );
          final fields = patch.apply(events[index] as Map<String, Object?>);
          events[index] = fields;
          document['events'] = events;
          final edited = WorkspaceData.decode(
            jsonEncode({
              'events': [fields],
              'tasks': [],
              'notes': [],
            }),
          ).events.single;
          final WorkspaceRevision revision;
          try {
            revision = await store.save(
              WorkspaceMutation.workspace(jsonEncode(document)),
              expectedRevision: head.revision,
            );
          } on WorkspaceRevisionConflict {
            continue;
          }
          written = true;
          if (mounted && localHead) {
            final updated = workspace.copyWith(
              events: _upsert(workspace.events, edited, (event) => event.id),
            );
            _setWorkspaceState(() {
              _persistedRevision = revision.revision;
              _savedWorkspace = updated;
              _assignData(updated);
              if (_inspected case final CalendarEvent selected
                  when selected.id == edited.id) {
                _inspected = edited;
              }
            });
            _queueReminderSync(updated);
          } else if (mounted) {
            await _refreshCalendarEditWorkspace(revision, edited.id);
          }
          return const CalendarEditResult.saved();
        }
        return const CalendarEditResult.failed(
          'The workspace changed while saving. Try again.',
        );
      } on Object {
        if (written) {
          if (mounted) _inform('Event saved. Reopen Easy to refresh the view.');
          return const CalendarEditResult.saved();
        }
        return const CalendarEditResult.failed(
          'The event could not be saved. Your edits are still here.',
        );
      } finally {
        if (mounted) {
          _setWorkspaceState(() => _reviewSaving = false);
          if (written) {
            _queueAutomationCalendarCheck();
            _queueTodayFit();
          }
        }
      }
    });
    _pendingSave = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  Future<void> _refreshCalendarEditWorkspace(
    WorkspaceRevision revision,
    String id,
  ) async {
    final inspected = _inspected;
    await _loadRevision(revision);
    if (mounted && inspected is CalendarEvent && inspected.id == id) {
      _setWorkspaceState(() {
        _inspected = _data.events.where((event) => event.id == id).firstOrNull;
      });
    }
  }
}
