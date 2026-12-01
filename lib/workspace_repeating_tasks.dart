part of 'main.dart';

extension _WorkspaceRepeatingTasks on _WorkspaceState {
  List<TaskItem> get _workspaceTasks =>
      _taskFeed.workspaceTasks(_data.tasks, _today);

  void _readTaskFeed() {
    try {
      _taskFeed = TaskWorkspaceFeed(
        readTaskSeries(_data.sections[recurringTasksSection]),
      );
      _taskSeriesUnreadable = false;
    } catch (_) {
      _taskFeed = TaskWorkspaceFeed();
      _taskSeriesUnreadable = true;
    }
  }

  WorkspaceData _withTaskSeries(
    WorkspaceData previous,
    List<RecurringTaskSeries> series,
  ) => previous.withSection(recurringTasksSection, [
    for (final item in series) item.toJson(),
  ]);

  Future<void> _saveTaskSeries(
    RecurringTaskSeries series, {
    AutomationEvent? completed,
  }) async {
    final previous = _data;
    final updated = _upsert(_taskFeed.series, series, (item) => item.id);
    if (_taskSeriesUnreadable || updated.length > maximumTaskSeries) {
      throw const FormatException('This repeating task could not be stored.');
    }
    await _commitReviewedData(
      previous,
      _withAutomationEvents(_withTaskSeries(previous, updated), [?completed]),
    );
  }

  TaskSeriesRow? _repeatingTask(Object? record) => record is TaskItem
      ? _taskFeed.row(
          record.id,
          _data.tasks,
          _today,
          taskDay:
              _destination == _Destination.today ||
                  _inspectedReturnDestination == _Destination.today
              ? _today
              : _calendarDate,
        )
      : null;

  Iterable<TaskItem> _calendarDayTasks(FocusMode? mode) {
    final tasks = _taskFeed.tasksForDay(_data.tasks, _calendarDate);
    return mode?.categories == null
        ? tasks
        : tasks.where((task) => _modeIncludes(mode, task.category));
  }

  List<TaskItem> _homeDayTasks(FocusMode? mode, List<TaskItem> tasks) {
    final extra = [
      for (final task in _taskFeed.additionalRecurringTasksForToday(
        _data.tasks,
        _today,
      ))
        if (_modeIncludes(mode, task.category)) task,
    ];
    return extra.isEmpty ? tasks : [...tasks, ...extra];
  }

  bool _canRepeatTask(Object? record) =>
      record is TaskItem &&
      !record.done &&
      !_taskSeriesUnreadable &&
      !_taskFeed.ids.contains(record.id);

  Iterable<TaskItem> _captureTaskMatches(DateTime when) =>
      _taskFeed.reviewTasks(_data.tasks, when.toLocal());

  TaskItem? _linkedTaskOccurrence(String id) {
    if (!_taskFeed.ids.contains(id)) return null;
    for (final task in _workspaceTasks) {
      if (!task.done && _repeatingTask(task)?.series.id == id) return task;
    }
    return null;
  }

  Future<void> _setTaskRepeat(TaskItem task) async {
    if (!_canRepeatTask(task) || _reviewSaving) return;
    final row = _repeatingTask(task);
    final selected = await showTaskRepeatEditor(
      context,
      startDate: row?.occurrence.scheduledDate ?? task.date ?? _today,
      initialRule: row?.occurrence.rule,
      initialReminder: row?.occurrence.reminder,
      supportsReminderDelivery: _supportsReminders,
    );
    if (!mounted || selected == null) return;
    try {
      if (row == null) {
        if (!_data.tasks.any((item) => identical(item, task)) ||
            !_canRepeatTask(task)) {
          _inform('The task changed. Open it again to set a repeat.');
          return;
        }
        await _saveTaskSeries(
          RecurringTaskSeries(
            id: task.id,
            task: task.withDate(task.date ?? selected.startDate),
            rule: selected.rule,
            startDate: selected.startDate,
            timeZoneId: _planningPreferences()?.timeZoneId,
            reminder: selected.reminder,
          ),
        );
      } else {
        await _applyTaskRepeatSettings(row, selected);
      }
    } on RecurringTaskScheduleException catch (error) {
      if (mounted) _inform(error.issue.message);
    } catch (_) {
      if (mounted) _inform('The repeat could not be saved.');
    }
  }

  Future<void> _applyTaskRepeatSettings(
    TaskSeriesRow row,
    TaskRepeatSettings settings,
  ) async {
    final scope = await showTaskOccurrenceScopeDialog(
      context,
      skipping: false,
      allowSingle: false,
    );
    if (!mounted || scope == null || !_taskFeed.series.contains(row.series)) {
      return;
    }
    await _saveTaskSeries(
      row.series.edit(
        row.occurrence,
        scope: scope,
        task: row.series.fieldsForDate(row.occurrence, settings.startDate),
        rule: settings.rule,
        startDate: settings.startDate,
        reminder: settings.reminder,
        clearReminder: settings.reminder == null,
      ),
    );
  }

  Future<void> _editRepeatingTask(TaskSeriesRow row) async {
    if (row.task.done) {
      _inform('Reopen the task to edit this occurrence.');
      return;
    }
    final scope = await showTaskOccurrenceScopeDialog(context, skipping: false);
    if (!mounted || scope == null || !_taskFeed.series.contains(row.series)) {
      return;
    }
    final original = _storedTaskSeries(_data.sections)
        .where((value) => value is Map && value['id'] == row.series.id)
        .firstOrNull;
    if (original == null) return;
    final originalSeriesJson = jsonEncode(original);
    await _showEditor(
      RecordEditor(
        date: row.occurrence.scheduledDate,
        kind: RecordKind.task,
        task: row.task,
        taskItems: _workspaceTasks,
        saveTaskEdit: (draft, _) =>
            _saveReviewedRepeatingTask(row, originalSeriesJson, scope, draft),
      ),
      allowImplicitDismissal: false,
    );
  }

  List<Object?> _storedTaskSeries(Map<String, Object?> document) =>
      document[recurringTasksSection] as List<Object?>? ?? const [];

  Future<TaskEditResult> _saveReviewedRepeatingTask(
    TaskSeriesRow row,
    String originalSeriesJson,
    InternalOccurrenceScope scope,
    TaskItem draft,
  ) async {
    if (_reviewSaving) await _pendingSave;
    if (!mounted || _reviewSaving) {
      return const TaskEditResult.failed(
        'Another change is being saved. Try again in a moment.',
      );
    }
    final changesLinks =
        row.task.parentId != draft.parentId ||
        !listEquals(row.task.prerequisiteIds, draft.prerequisiteIds);
    _setWorkspaceState(() => _reviewSaving = true);
    final operation = _pendingSave.then((_) async {
      var written = false;
      try {
        if (!mounted || !_hasDurableLocalState) {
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
          final document =
              jsonDecode(head.snapshot.workspaceJson) as Map<String, Object?>;
          final entries = _storedTaskSeries(document);
          final index = entries.indexWhere(
            (value) => value is Map && value['id'] == row.series.id,
          );
          if (index == -1 || jsonEncode(entries[index]) != originalSeriesJson) {
            if (!localHead) await _loadRevision(head);
            return TaskEditResult.failed(
              index == -1
                  ? 'This repeating task is no longer available. Your edits are still here.'
                  : 'This repeating task changed since you opened it. Your edits are still here.',
            );
          }
          if (changesLinks) {
            final items = localHead
                ? _workspaceTasks
                : TaskWorkspaceFeed(readTaskSeries(entries)).workspaceTasks(
                    WorkspaceData.decode(head.snapshot.workspaceJson).tasks,
                    _today,
                  );
            if (_taskEditIssue(items, row.task, draft) case final issue?) {
              return TaskEditResult.failed(issue);
            }
          }
          final changed = row.series.edit(
            row.occurrence,
            scope: scope,
            task: draft,
          );
          final updatedEntries = List.of(entries);
          // A broader edit can consume the selected occurrence's override.
          updatedEntries[index] =
              Map<String, Object?>.of(entries[index] as Map<String, Object?>)
                ..remove('edits')
                ..addAll(changed.toJson());
          document[recurringTasksSection] = updatedEntries;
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
              recurringTasksSection,
              updatedEntries,
            );
            _setWorkspaceState(() {
              _persistedRevision = revision.revision;
              _savedWorkspace = updated;
              _assignData(updated);
            });
            _queueReminderSync(updated);
            _queueAutomationCalendarCheck();
            _queueTodayFit();
          } else if (mounted) {
            await _loadRevision(revision);
          }
          return const TaskEditResult.saved();
        }
        return const TaskEditResult.failed(
          'The workspace changed while saving. Try again.',
        );
      } on RecurringTaskScheduleException catch (error) {
        return TaskEditResult.failed(error.issue.message);
      } on Object {
        if (written) {
          if (mounted) _inform('Task saved. Reopen Easy to refresh the view.');
          return const TaskEditResult.saved();
        }
        return const TaskEditResult.failed(
          'The repeating task could not be saved. Your edits are still here.',
        );
      } finally {
        if (mounted) _setWorkspaceState(() => _reviewSaving = false);
      }
    });
    _pendingSave = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  Future<void> _skipRepeatingTask(TaskSeriesRow row) async {
    if (row.task.done) {
      _inform('Reopen the task to skip it.');
      return;
    }
    final scope = await showTaskOccurrenceScopeDialog(context, skipping: true);
    if (!mounted || scope == null || !_taskFeed.series.contains(row.series)) {
      return;
    }
    try {
      await _saveTaskSeries(row.series.skip(row.occurrence, scope: scope));
    } catch (_) {
      if (mounted) _inform('The repeating task could not be skipped.');
    }
  }

  Future<bool> _toggleRepeatingTask(
    TaskSeriesRow row, {
    required bool showFailure,
  }) async {
    final done = !row.task.done;
    final next = done
        ? row.series.complete(row.occurrence, at: DateTime.now().toUtc())
        : row.series.reopen(row.occurrence);
    try {
      await _saveTaskSeries(
        next,
        completed: done ? _automationForRepeatedTask(next, row.task.id) : null,
      );
    } catch (_) {
      if (mounted && showFailure) _showTaskFeedback(_taskCompletionFailure);
      return false;
    }
    if (!mounted) return true;
    _showTaskFeedback(
      done ? 'Task completed' : 'Task reopened',
      undo: () => unawaited(_undoRepeatingToggle(row, next.revision)),
    );
    return true;
  }

  Future<void> _undoRepeatingToggle(TaskSeriesRow before, int revision) async {
    final current = _taskFeed.row(
      before.task.id,
      _data.tasks,
      _today,
      sourceDate: before.occurrence.scheduledDate,
    );
    if (current == null || current.series.revision != revision) {
      _inform('The repeating task changed after this action.');
      return;
    }
    try {
      await _saveTaskSeries(
        before.task.done
            ? current.series.complete(
                current.occurrence,
                at: before.task.completedAt!,
              )
            : current.series.reopen(current.occurrence),
      );
    } catch (_) {
      if (mounted) _inform('The task could not be restored.');
    }
  }
}
