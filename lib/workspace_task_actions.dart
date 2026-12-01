part of 'main.dart';

const _taskCaptureDefaultsKey = 'taskCaptureDefaults';
const _usualTaskDefaults = TaskCaptureDefaults(
  placement: TaskCapturePlacement.today,
);

extension _WorkspaceTaskActions on _WorkspaceState {
  TaskCaptureDefaults get _captureDefaults {
    final saved = _data.sections[_taskCaptureDefaultsKey];
    try {
      return saved is Map<String, Object?>
          ? TaskCaptureDefaults.fromJson(saved)
          : _usualTaskDefaults;
    } catch (_) {
      return _usualTaskDefaults;
    }
  }

  String? _defaultTaskCategory(TaskCaptureDefaults defaults) {
    final configured = defaults.categoryId;
    if (configured?.isEmpty == true) return '';
    final catalog = _catalog;
    final category = catalog.resolve(configured);
    return category != null && !category.archived
        ? category.id
        : _preferredFocusCategory;
  }

  String? _reviewDefaultCategory(CaptureProposal proposal) {
    final fallback = _catalog.resolve('personal')?.archived == true
        ? ''
        : 'personal';
    return switch (proposal.draft.kind) {
      CaptureIntentKind.task =>
        _defaultTaskCategory(_captureDefaults) ?? fallback,
      CaptureIntentKind.event => _preferredFocusCategory ?? fallback,
      CaptureIntentKind.note => _preferredFocusCategory,
      CaptureIntentKind.workout => 'gym',
      CaptureIntentKind.meal => 'health',
      CaptureIntentKind.completeTask => null,
    };
  }

  Future<void> _openTaskDefaults() async {
    final selected = await showTaskCaptureDefaultsEditor(
      context,
      defaults: _captureDefaults,
      categories: _catalog,
    );
    if (!mounted || selected == null) return;
    final previous = _data;
    try {
      await _commitReviewedData(
        previous,
        previous.withSection(_taskCaptureDefaultsKey, selected.toJson()),
      );
    } catch (_) {
      if (mounted) _inform('Task defaults could not be saved.');
    }
  }

  bool _canAddSubtask(Object? record) =>
      record is TaskItem &&
      !record.done &&
      !_taskFeed.ids.contains(record.id) &&
      _repeatingTask(record) == null;

  Future<void> _addSubtask(TaskItem parent) async {
    if (!_canAddSubtask(parent) || _reviewSaving) return;
    await _showEditor(
      RecordEditor(
        date: _today,
        kind: RecordKind.task,
        initialCategory: _catalog.canonicalId(parent.category),
        initialTaskParentId: parent.id,
        taskItems: _data.tasks,
        saveTaskEdit: (draft, _) async {
          final problem = await _saveQuickCapture(draft, subtask: true);
          return problem == null
              ? const TaskEditResult.saved()
              : TaskEditResult.failed(problem);
        },
      ),
      allowImplicitDismissal: false,
    );
  }

  Future<void> _breakDownTask(TaskItem parent) async {
    if (!_canAddSubtask(parent) || _reviewSaving) return;
    final review = proposeTaskBreakdown(parent, existingTasks: _data.tasks);
    final runtime = _ai;
    final approved = await showTaskBreakdownReview(
      context,
      review: review,
      canIncludeTaskNotes: canIncludeBreakdownNotes(parent.notes),
      onSuggest:
          runtime != null &&
              _allows(EasyFeature.ai) &&
              runtime.settings.route != AiRoute.offline
          ? (sheetContext, {required includeTaskNotes}) => _suggestTaskSteps(
              runtime,
              parent,
              sheetContext,
              includeTaskNotes: includeTaskNotes,
            )
          : null,
    );
    if (approved == null || !mounted) return;
    final previous = _data;
    final now = DateTime.now().microsecondsSinceEpoch;
    var ordinal = 0;
    final children = approved.createChildren(
      currentTasks: previous.tasks,
      nextId: () => 'subtask-$now-${ordinal++}',
    );
    final current = previous.tasks
        .where((task) => task.id == parent.id)
        .firstOrNull;
    if (children == null || !_canAddSubtask(current)) {
      _inform('The task changed. Open it again to review its steps.');
      return;
    }
    try {
      await _commitReviewedData(
        previous,
        previous.copyWith(tasks: [...previous.tasks, ...children]),
      );
      if (mounted) {
        _inform(
          children.length == 1
              ? 'Subtask added'
              : '${children.length} subtasks added',
        );
      }
    } catch (_) {
      if (mounted) _inform('The selected steps could not be saved.');
    }
  }

  Future<({List<String> steps, String? message})> _suggestTaskSteps(
    AiRuntime runtime,
    TaskItem parent,
    BuildContext sheetContext, {
    required bool includeTaskNotes,
  }) async {
    AiCaptureRevision? current(String id) {
      if (!mounted ||
          !sheetContext.mounted ||
          id != parent.id ||
          !_allows(EasyFeature.ai)) {
        return null;
      }
      final task = _data.tasks.where((task) => task.id == id).firstOrNull;
      if (task == null ||
          !_canAddSubtask(task) ||
          task.title != parent.title ||
          task.category != parent.category ||
          task.parentId != parent.parentId ||
          (includeTaskNotes && task.notes != parent.notes)) {
        return null;
      }
      return (sourceRevision: 0, contextRevision: 0);
    }

    final result = await runtime.runTaskBreakdown(
      source: CaptureInput(
        id: parent.id,
        revision: 0,
        text: parent.title,
        context: CaptureContext(anchor: DateTime.now()),
      ),
      reviewedNotes: includeTaskNotes ? parent.notes : null,
      currentRevision: current,
      authorize: (preview) async =>
          sheetContext.mounted &&
          await showAiTransmissionDialog(sheetContext, preview),
    );
    final message =
        result.message ??
        switch (result.status) {
          AiRunStatus.ready || AiRunStatus.declined => null,
          AiRunStatus.stale => 'This task changed. Reopen it to suggest steps.',
          AiRunStatus.busy =>
            'Finish the current AI request before suggesting steps.',
          _ => 'AI suggestions are unavailable.',
        };
    return (steps: result.value ?? const [], message: message);
  }
}
