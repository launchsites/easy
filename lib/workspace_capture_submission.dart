part of 'main.dart';

extension _WorkspaceCaptureSubmission on _WorkspaceState {
  Future<String?> _saveQuickCapture(Object record) async {
    if (_reviewSaving) await _pendingSave;
    if (!mounted || _reviewSaving) {
      return 'Another change is being saved. Try again in a moment.';
    }
    final mutation = switch (record) {
      TypedCalendarSeries(:final original, :final series) =>
        WorkspaceMutation.addCalendarSeries(
          workspaceEventJson(original),
          series.toJson(),
        ),
      CalendarEvent event => WorkspaceMutation.addRecord(
        WorkspaceRecordCollection.events,
        workspaceEventJson(event),
      ),
      TaskItem task => WorkspaceMutation.addRecord(
        WorkspaceRecordCollection.tasks,
        workspaceTaskJson(task),
      ),
      NoteItem note => WorkspaceMutation.addRecord(
        WorkspaceRecordCollection.notes,
        note.toJson(),
      ),
      _ => throw ArgumentError('Unsupported capture record.'),
    };
    final id = record is TypedCalendarSeries
        ? record.original.id
        : _recordId(record);
    _setWorkspaceState(() => _reviewSaving = true);
    final operation = _pendingSave.then((_) async {
      var accepted = false;
      try {
        if (!mounted ||
            !identical(_data, _savedWorkspace) ||
            !identical(_gymSessions, _savedGymSessions) ||
            !identical(_workoutPlans, _savedWorkoutPlans)) {
          return 'Another change in this window has not saved. Your capture is still here.';
        }
        final before = _persistedRevision!;
        // An independent insert is applied to the store's current snapshot.
        // Supplying this window's older revision would reject safe additions.
        final saved = await _store!.save(
          mutation,
          operationId: 'typed-capture/$id',
        );
        accepted = true;
        if (!mounted) return null;
        if (record is TypedCalendarSeries || saved.revision != before + 1) {
          await _loadRevision(saved);
          return null;
        }
        final updated = switch (record) {
          CalendarEvent event => _data.copyWith(
            events: [..._data.events, event],
          ),
          TaskItem task => _data.copyWith(tasks: [..._data.tasks, task]),
          NoteItem note => _data.copyWith(notes: [..._data.notes, note]),
          _ => _data,
        };
        _setWorkspaceState(() {
          _persistedRevision = saved.revision;
          _savedWorkspace = updated;
          _assignData(updated);
        });
        _queueReminderSync(updated);
        return null;
      } on Object {
        if (accepted) {
          if (mounted) {
            _inform('Capture saved. Reopen Easy to refresh your workspace.');
          }
          return null;
        }
        return 'The capture could not be saved. Your text is still here.';
      } finally {
        if (mounted) {
          _setWorkspaceState(() => _reviewSaving = false);
          if (accepted) {
            _queueAutomationCalendarCheck();
            _queueTodayFit();
          }
        }
      }
    });
    _pendingSave = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }
}
