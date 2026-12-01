part of 'main.dart';

extension _WorkspaceTaskEdit on _WorkspaceState {
  Future<void> _editWorkspaceTask(TaskItem task) async {
    await _showEditor(
      RecordEditor(
        date: _destination == _Destination.calendar ? _calendarDate : _today,
        kind: RecordKind.task,
        task: task,
        taskItems: _data.tasks,
        saveTaskEdit: (draft, reviewed) =>
            _saveWorkspaceTaskEdit(task, draft, reviewed),
      ),
      allowImplicitDismissal: false,
    );
  }

  Future<TaskEditResult> _saveWorkspaceTaskEdit(
    TaskItem original,
    TaskItem draft,
    TaskEditConflict? reviewed,
  ) async {
    if (_reviewSaving) await _pendingSave;
    if (!mounted || _reviewSaving) {
      return const TaskEditResult.failed(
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
          return const TaskEditResult.failed(
            'Another change in this window has not saved. Your edits are still here.',
          );
        }
        final store = _store!;
        for (var attempt = 0; attempt < 3; attempt++) {
          final head = await store.read();
          if (!mounted) {
            return const TaskEditResult.failed('The editor is closed.');
          }
          final localHead = head.revision == _persistedRevision;
          final workspace = localHead
              ? _savedWorkspace!
              : WorkspaceData.decode(head.snapshot.workspaceJson);
          final current = workspace.tasks
              .where((task) => task.id == original.id)
              .firstOrNull;
          if (current == null) {
            return const TaskEditResult.failed(
              'This task was removed. Your edits are still here.',
            );
          }
          final repeats = localHead
              ? _taskFeed.ids.contains(original.id)
              : readTaskSeries(workspace.sections[recurringTasksSection])
                    .any((series) => series.id == original.id);
          if (repeats) {
            return const TaskEditResult.failed(
              'This task now repeats. Reopen it to edit the repeat.',
            );
          }
          final patch = TaskEditPatch(
            original: original,
            draft: draft,
            saved: current,
            reviewed: reviewed,
          );
          if (patch.conflicts.isNotEmpty) {
            final relatedIds = {?current.parentId, ...current.prerequisiteIds};
            return TaskEditResult.conflict(
              TaskEditConflict(
                current,
                patch.conflicts,
                relatedTitles: {
                  for (final task in workspace.tasks)
                    if (relatedIds.contains(task.id)) task.id: task.title,
                },
              ),
            );
          }
          if (!patch.hasChanges) {
            if (!localHead) await _refreshTaskEditorWorkspace(head, current.id);
            return const TaskEditResult.saved();
          }

          final document =
              jsonDecode(head.snapshot.workspaceJson) as Map<String, Object?>;
          final tasks = List<Object?>.of(document['tasks'] as List);
          final index = tasks.indexWhere(
            (item) => item is Map && item['id'] == current.id,
          );
          final fields = patch.apply(tasks[index] as Map<String, Object?>);
          tasks[index] = fields;
          document['tasks'] = tasks;
          final edited = WorkspaceData.decode(
            jsonEncode({
              'tasks': [fields],
              'notes': [],
              'events': [],
            }),
          ).tasks.single;
          if (_taskEditIssue(workspace.tasks, current, edited)
              case final issue?) {
            return TaskEditResult.failed(issue);
          }
          final WorkspaceRevision saved;
          try {
            saved = await store.save(
              WorkspaceMutation.workspace(jsonEncode(document)),
              expectedRevision: head.revision,
            );
          } on WorkspaceRevisionConflict {
            continue;
          }
          written = true;
          if (mounted && localHead) {
            final updated = workspace.copyWith(
              tasks: _upsert(workspace.tasks, edited, (task) => task.id),
            );
            _setWorkspaceState(() {
              _persistedRevision = saved.revision;
              _savedWorkspace = updated;
              _assignData(updated);
            });
            _queueReminderSync(updated);
          } else if (mounted) {
            await _refreshTaskEditorWorkspace(saved, current.id);
          }
          return const TaskEditResult.saved();
        }
        return const TaskEditResult.failed(
          'The workspace changed while saving. Try again.',
        );
      } on Object {
        if (written) {
          if (mounted) _inform('Task saved. Reopen Easy to refresh the view.');
          return const TaskEditResult.saved();
        }
        return const TaskEditResult.failed(
          'The task could not be saved. Your edits are still here.',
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

  Future<void> _refreshTaskEditorWorkspace(
    WorkspaceRevision revision,
    String id,
  ) async {
    final inspected = _inspected;
    await _loadRevision(revision);
    if (mounted && inspected is TaskItem && inspected.id == id) {
      _setWorkspaceState(() {
        _inspected = _data.tasks.where((task) => task.id == id).firstOrNull;
      });
    }
  }
}

String? _taskEditIssue(
  List<TaskItem> tasks,
  TaskItem current,
  TaskItem edited,
) {
  if (current.parentId != edited.parentId) {
    final issue = taskParentIssue(tasks, edited.id, edited.parentId);
    if (issue != null) return issue.message;
  }
  if (!listEquals(current.prerequisiteIds, edited.prerequisiteIds)) {
    final issue = taskPrerequisiteIssue(
      tasks,
      edited.id,
      edited.prerequisiteIds,
    );
    if (issue != null) return issue.message;
  }
  if (current.allowSplit != edited.allowSplit ||
      current.estimatedMinutes != edited.estimatedMinutes ||
      current.minimumChunkMinutes != edited.minimumChunkMinutes) {
    final issue = taskSplitIssue(
      allowSplit: edited.allowSplit,
      minimumChunkMinutes: edited.minimumChunkMinutes,
      estimatedMinutes: edited.estimatedMinutes,
    );
    if (issue != null) return issue;
  }
  final start = edited.earliestStart?.toLocal();
  final deadlineChanged =
      current.date != edited.date ||
      current.dueAt != edited.dueAt ||
      current.earliestStart != edited.earliestStart;
  if (start != null && deadlineChanged) {
    final due = edited.dueAt;
    final day = edited.date;
    if (due != null && start.isAfter(due)) {
      return 'Earliest start must be on or before the due time.';
    }
    if (due == null && day != null && dateOnly(start).isAfter(dateOnly(day))) {
      return 'Earliest start must be on or before the due date.';
    }
  }
  return null;
}
