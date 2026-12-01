part of 'main.dart';

final class _SubtaskSaveProblem implements Exception {
  const _SubtaskSaveProblem(this.message);

  final String message;
}

extension _WorkspaceCaptureSubmission on _WorkspaceState {
  Future<String?> _saveQuickCapture(
    Object record, {
    bool subtask = false,
  }) async {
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
          return subtask
              ? 'Another change in this window has not saved. Your text is still here.'
              : 'Another change in this window has not saved. Your capture is still here.';
        }
        final before = _persistedRevision!;
        // An independent insert is applied to the store's current snapshot.
        // Supplying this window's older revision would reject safe additions.
        final store = _store!;
        final operationId = 'typed-capture/$id';
        final saved = subtask && record is TaskItem
            ? await _insertReviewedSubtask(store, mutation, operationId, record)
            : await store.save(mutation, operationId: operationId);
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
      } on _SubtaskSaveProblem catch (problem) {
        return problem.message;
      } on Object {
        if (accepted) {
          if (mounted) {
            _inform(
              subtask
                  ? 'Subtask saved. Reopen Easy to refresh your workspace.'
                  : 'Capture saved. Reopen Easy to refresh your workspace.',
            );
          }
          return null;
        }
        return subtask
            ? 'The subtask could not be saved. Your text is still here.'
            : 'The capture could not be saved. Your text is still here.';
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

  Future<WorkspaceRevision> _insertReviewedSubtask(
    WorkspaceStore store,
    WorkspaceMutation mutation,
    String operationId,
    TaskItem draft,
  ) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final head = await store.read();
      if (!mounted) throw const _SubtaskSaveProblem('The editor is closed.');
      final localHead = head.revision == _persistedRevision;
      final workspace = localHead
          ? _savedWorkspace!
          : WorkspaceData.decode(head.snapshot.workspaceJson);
      // An occupied ID still needs the store to verify the operation receipt.
      if (!workspace.tasks.any((task) => task.id == draft.id)) {
        if (_subtaskLinkIssue(workspace, draft, localHead: localHead)
            case final problem?) {
          if (!localHead) await _loadRevision(head);
          throw _SubtaskSaveProblem(problem);
        }
      }
      try {
        return await store.save(
          mutation,
          expectedRevision: head.revision,
          operationId: operationId,
        );
      } on WorkspaceRevisionConflict {
        continue;
      }
    }
    throw const _SubtaskSaveProblem(
      'The workspace changed while saving. Try again.',
    );
  }

  String? _subtaskLinkIssue(
    WorkspaceData workspace,
    TaskItem draft, {
    required bool localHead,
  }) {
    if (draft.parentId case final id?) {
      final parent = workspace.tasks.where((task) => task.id == id).firstOrNull;
      final repeats = localHead
          ? _taskFeed.ids.contains(id)
          : readTaskSeries(workspace.sections[recurringTasksSection])
                .any((series) => series.id == id);
      if (parent == null || parent.done || repeats) {
        return 'The selected parent is no longer available. Your text is still here.';
      }
    }
    return taskParentIssue(
          workspace.tasks,
          draft.id,
          draft.parentId,
        )?.message ??
        taskPrerequisiteIssue(
          workspace.tasks,
          draft.id,
          draft.prerequisiteIds,
        )?.message;
  }
}
