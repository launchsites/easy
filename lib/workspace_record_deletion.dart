part of 'main.dart';

const _localDeletionReceipts = 'localRecordDeletionReceipts';
const _maximumLocalDeletionReceipts = 128;

typedef _LocalRecordIdentity = ({WorkspaceRecordCollection kind, String id});
typedef _ReviewedDeletion = ({
  _LocalRecordIdentity record,
  Map<String, Object?> original,
  Set<String> children,
  String nonce,
});
typedef _DeletedLocalRecord = ({
  _LocalRecordIdentity record,
  Map<String, Object?> original,
  Map<String, Map<String, Object?>> detached,
  String nonce,
});

class _LocalRecordChange {
  const _LocalRecordChange.ready(this.document, {this.deleted})
    : problem = null,
      retryable = false;

  const _LocalRecordChange.blocked(this.problem, {this.retryable = false})
    : document = null,
      deleted = null;

  final Map<String, Object?>? document;
  final _DeletedLocalRecord? deleted;
  final String? problem;
  final bool retryable;
}

extension _WorkspaceRecordDeletion on _WorkspaceState {
  bool get _hasDurableLocalState =>
      identical(_data, _savedWorkspace) &&
      identical(_gymSessions, _savedGymSessions) &&
      identical(_workoutPlans, _savedWorkoutPlans);

  Future<void> _confirmLocalRecordDeletion(Object selected) async {
    if (_recordDeletionOpen || _reviewSaving) return;
    final record = _localIdentity(selected);
    if (record == null) return;
    _recordDeletionOpen = true;
    try {
      await _pendingSave;
      if (!mounted || _reviewSaving) return;
      if (!_hasDurableLocalState) {
        _localRecordFeedback(
          'Save the changes in this window before deleting.',
        );
        return;
      }
      final head = await _store!.read();
      if (!mounted || _reviewSaving || !_hasDurableLocalState) return;
      final document = _deletionDocument(head);
      final records = _deletionRecords(document, record);
      final original = records
          .where((row) => row['id'] == record.id)
          .firstOrNull;
      final problem = _deletionProblem(document, record, original);
      if (problem != null ||
          !_sameSelectedLocalRecord(selected, record, original!)) {
        if (head.revision != _persistedRevision) {
          await _refreshAfterLocalRecordChange(head);
        }
        if (mounted) {
          _localRecordFeedback(
            problem ??
                'This ${_recordKind(selected).name} changed. Review it again before deleting.',
          );
        }
        return;
      }
      final children = _directChildIds(record, records);
      final reviewed = (
        record: record,
        original: original,
        children: children,
        nonce: freshNoteIdentity('record-delete'),
      );
      final count = children.length;
      final kind = _recordKind(selected).name;
      final didConfirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text('Delete $kind?'),
          content: Text(
            [
              _recordTitle(selected),
              if (count == 1) 'Its subtask will become a standalone task.',
              if (count > 1)
                'Its $count subtasks will become standalone tasks.',
            ].join('\n\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (didConfirm == true && mounted) {
        await _deleteReviewedLocalRecord(reviewed);
      }
    } on Object {
      if (mounted) {
        _localRecordFeedback('The record could not be reviewed for deletion.');
      }
    } finally {
      _recordDeletionOpen = false;
    }
  }

  Future<void> _deleteReviewedLocalRecord(_ReviewedDeletion reviewed) async {
    final outcome = await _writeLocalRecordChange(
      reviewed.record,
      deleting: true,
      prepare: (document) => _prepareDelete(document, reviewed),
    );
    if (!mounted) return;
    if (outcome.problem case final problem?) {
      _localRecordFeedback(
        problem,
        retry: outcome.retryable
            ? () => _deleteReviewedLocalRecord(reviewed)
            : null,
      );
    } else if (outcome.deleted case final deleted?) {
      _localRecordFeedback(
        '${spaceName(_localDeletionKind(deleted.record))} deleted',
        undo: () => _undoLocalRecordDeletion(deleted),
      );
    }
  }

  Future<void> _undoLocalRecordDeletion(_DeletedLocalRecord deleted) async {
    final outcome = await _writeLocalRecordChange(
      deleted.record,
      deleting: false,
      prepare: (document) => _prepareUndo(document, deleted),
    );
    if (!mounted) return;
    final kind = _localDeletionKind(deleted.record);
    if (outcome.problem case final problem?) {
      _localRecordFeedback(
        problem,
        retry: outcome.retryable
            ? () => _undoLocalRecordDeletion(deleted)
            : null,
      );
    } else {
      _localRecordFeedback('${spaceName(kind)} restored');
    }
  }

  Future<_LocalRecordChange> _writeLocalRecordChange(
    _LocalRecordIdentity record, {
    required bool deleting,
    required _LocalRecordChange Function(Map<String, Object?> document) prepare,
  }) async {
    if (_reviewSaving) await _pendingSave;
    if (!mounted || _reviewSaving) {
      return const _LocalRecordChange.blocked(
        'Another change is being saved. Try again in a moment.',
        retryable: true,
      );
    }
    _setWorkspaceState(() => _reviewSaving = true);
    final operation = _pendingSave.then((_) async {
      _LocalRecordChange? accepted;
      try {
        if (!mounted || !_hasDurableLocalState) {
          return const _LocalRecordChange.blocked(
            'Save the changes in this window before trying again.',
            retryable: true,
          );
        }
        final store = _store!;
        for (var attempt = 0; attempt < 3; attempt++) {
          final head = await store.read();
          if (!mounted) {
            return const _LocalRecordChange.blocked('The workspace is closed.');
          }
          final localHead = head.revision == _persistedRevision;
          final change = prepare(_deletionDocument(head));
          final document = change.document;
          if (document == null) {
            if (!localHead) await _refreshAfterLocalRecordChange(head);
            return change;
          }
          final WorkspaceRevision revision;
          try {
            revision = await store.save(
              WorkspaceMutation.workspace(jsonEncode(document)),
              expectedRevision: head.revision,
            );
          } on WorkspaceRevisionConflict {
            continue;
          }
          accepted = change;
          if (!mounted) return change;
          if (deleting && _localIdentity(_inspected) == record) {
            _setWorkspaceState(_clearRecordSelection);
          }
          if (!localHead) {
            await _refreshAfterLocalRecordChange(revision);
          } else {
            final decoded = WorkspaceData.decode(
              revision.snapshot.workspaceJson,
            );
            final sections = {..._data.sections}
              ..remove(_localDeletionReceipts);
            if (decoded.sections[_localDeletionReceipts] case final receipts?) {
              sections[_localDeletionReceipts] = receipts;
            }
            final isTask = record.kind == WorkspaceRecordCollection.tasks;
            final updated = _data.copyWith(
              tasks: isTask ? decoded.tasks : null,
              events: isTask ? null : decoded.events,
              sections: sections,
            );
            _setWorkspaceState(() {
              _persistedRevision = revision.revision;
              _savedWorkspace = updated;
              _assignData(updated);
            });
            _queueReminderSync(updated);
          }
          return change;
        }
        return const _LocalRecordChange.blocked(
          'The workspace changed while saving. Try again.',
          retryable: true,
        );
      } on Object {
        if (accepted != null) return accepted;
        final kind = _localDeletionKind(record);
        return _LocalRecordChange.blocked(
          'The $kind could not be ${deleting ? 'deleted' : 'restored'}.',
          retryable: true,
        );
      } finally {
        if (mounted) {
          _setWorkspaceState(() => _reviewSaving = false);
          if (accepted != null) {
            _queueAutomationCalendarCheck();
            _queueTodayFit();
          }
        }
      }
    });
    _pendingSave = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  Future<void> _refreshAfterLocalRecordChange(
    WorkspaceRevision revision,
  ) async {
    final previous = _inspected;
    await _loadRevision(revision);
    if (!mounted) return;
    final current = switch (previous) {
      TaskItem(:final id) =>
        _data.tasks.where((item) => item.id == id).firstOrNull,
      CalendarEvent(:final id, isReadOnly: false) =>
        _data.events.where((item) => item.id == id).firstOrNull,
      NoteItem(:final id) =>
        _data.notes.where((item) => item.id == id).firstOrNull,
      _ => null,
    };
    if (current != null) _setWorkspaceState(() => _inspected = current);
  }

  void _localRecordFeedback(
    String message, {
    VoidCallback? undo,
    VoidCallback? retry,
  }) {
    final action = undo ?? retry;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          showCloseIcon: action != null,
          action: action == null
              ? null
              : SnackBarAction(
                  label: undo == null ? 'Retry' : 'Undo',
                  onPressed: action,
                ),
        ),
      );
  }
}

_LocalRecordIdentity? _localIdentity(Object? record) => switch (record) {
  TaskItem(:final id) => (kind: WorkspaceRecordCollection.tasks, id: id),
  CalendarEvent(:final id, isReadOnly: false) => (
    kind: WorkspaceRecordCollection.events,
    id: id,
  ),
  _ => null,
};

String _localDeletionKind(_LocalRecordIdentity record) =>
    record.kind == WorkspaceRecordCollection.tasks ? 'task' : 'event';

String _localDeletionKey(_LocalRecordIdentity record) =>
    '${record.kind.name}/${record.id}';

Map<String, String> _storedDeletionReceipts(Map<String, Object?> document) {
  final saved = document[_localDeletionReceipts];
  if (saved is! Map<String, Object?>) return {};
  final excess = saved.length - _maximumLocalDeletionReceipts;
  return {
    for (final entry in saved.entries.skip(excess > 0 ? excess : 0))
      if (entry.value case final String nonce) entry.key: nonce,
  };
}

Map<String, Object?> _deletionDocument(WorkspaceRevision head) =>
    jsonDecode(head.snapshot.workspaceJson) as Map<String, Object?>;

List<Map<String, Object?>> _deletionRecords(
  Map<String, Object?> document,
  _LocalRecordIdentity record,
) => (document[record.kind.name] as List).cast<Map<String, Object?>>();

Set<String> _directChildIds(
  _LocalRecordIdentity record,
  List<Map<String, Object?>> rows,
) => record.kind == WorkspaceRecordCollection.tasks
    ? {
        for (final row in rows)
          if (row['parentId'] == record.id) row['id']! as String,
      }
    : const {};

bool _localRecordRepeats(
  Map<String, Object?> document,
  _LocalRecordIdentity record,
) {
  if (record.kind == WorkspaceRecordCollection.tasks) {
    return readTaskSeries(document[recurringTasksSection])
        .any((series) => series.id == record.id);
  }
  return readInternalSeries(document[_recurringEventsKey])
      .any((series) => series.id == record.id);
}

String? _deletionProblem(
  Map<String, Object?> document,
  _LocalRecordIdentity record,
  Map<String, Object?>? original,
) {
  final kind = _localDeletionKind(record);
  if (_localRecordRepeats(document, record)) {
    return 'This $kind repeats. Open its occurrence to review it.';
  }
  if (original == null) return 'This $kind was already removed.';
  return null;
}

WorkspaceData _decodeDeletionRecord(
  _LocalRecordIdentity record,
  Map<String, Object?> value,
) => WorkspaceData.decode(
  jsonEncode({
    'tasks': [],
    'events': [],
    'notes': [],
    record.kind.name: [value],
  }),
);

bool _sameSelectedLocalRecord(
  Object selected,
  _LocalRecordIdentity record,
  Map<String, Object?> original,
) {
  final decoded = _decodeDeletionRecord(record, original);
  return switch (selected) {
    TaskItem() => _sameDeletionFields(
      workspaceTaskJson(selected),
      workspaceTaskJson(decoded.tasks.single),
    ),
    CalendarEvent() => _sameDeletionFields(
      workspaceEventJson(selected),
      workspaceEventJson(decoded.events.single),
    ),
    _ => false,
  };
}

_LocalRecordChange _prepareDelete(
  Map<String, Object?> document,
  _ReviewedDeletion review,
) {
  final record = review.record;
  final records = _deletionRecords(document, record);
  final current = records.where((row) => row['id'] == record.id).firstOrNull;
  if (_deletionProblem(document, record, current) case final problem?) {
    return _LocalRecordChange.blocked(problem);
  }
  if (!_sameDeletionFields(current, review.original)) {
    return _LocalRecordChange.blocked(
      'This ${_localDeletionKind(record)} changed. Review it again before deleting.',
    );
  }
  if (!setEquals(_directChildIds(record, records), review.children)) {
    return const _LocalRecordChange.blocked(
      'This task’s subtasks changed. Review it again before deleting.',
    );
  }
  final detached = <String, Map<String, Object?>>{};
  final remaining = [
    for (final row in records)
      if (row['id'] != record.id)
        if (review.children.contains(row['id']))
          detached[row['id']! as String] = Map<String, Object?>.of(row)
            ..remove('parentId')
        else
          row,
  ];
  final key = _localDeletionKey(record);
  final receipts = _storedDeletionReceipts(document)
    ..remove(key)
    ..[key] = review.nonce;
  if (receipts.length > _maximumLocalDeletionReceipts) {
    receipts.remove(receipts.keys.first);
  }
  return _LocalRecordChange.ready(
    {
      ...document,
      record.kind.name: remaining,
      _localDeletionReceipts: receipts,
    },
    deleted: (
      record: record,
      original: current!,
      detached: detached,
      nonce: review.nonce,
    ),
  );
}

_LocalRecordChange _prepareUndo(
  Map<String, Object?> document,
  _DeletedLocalRecord deleted,
) {
  final record = deleted.record;
  final records = _deletionRecords(document, record);
  final kind = _localDeletionKind(record);
  if (records.any((row) => row['id'] == record.id)) {
    return _LocalRecordChange.blocked(
      'This $kind is already in your workspace.',
    );
  }
  if (_localRecordRepeats(document, record)) {
    return _LocalRecordChange.blocked(
      'This $kind now repeats. Review it from your workspace.',
    );
  }
  final key = _localDeletionKey(record);
  final receipts = _storedDeletionReceipts(document);
  final latest = receipts[key];
  if (latest != deleted.nonce) {
    return _LocalRecordChange.blocked(
      latest == null
          ? 'This Undo expired. Use version history to recover the $kind.'
          : 'This $kind was deleted again. Use version history to review earlier changes.',
    );
  }
  receipts.remove(key);
  if (receipts.isEmpty) {
    document.remove(_localDeletionReceipts);
  } else {
    document[_localDeletionReceipts] = receipts;
  }
  final original = Map<String, Object?>.of(deleted.original);
  if (record.kind == WorkspaceRecordCollection.events) {
    return _LocalRecordChange.ready({
      ...document,
      record.kind.name: [...records, original],
    });
  }
  final workspace = WorkspaceData.decode(jsonEncode(document));
  var task = _decodeDeletionRecord(record, original).tasks.single;
  if (taskParentIssue(workspace.tasks, task.id, task.parentId) != null) {
    original.remove('parentId');
    task = task.withParent(null);
  }
  final hierarchy = TaskHierarchy([...workspace.tasks, task]);
  final restored = [
    for (final row in records)
      if (deleted.detached[row['id']] case final detached?
          when _sameDeletionFields(row, detached) &&
              hierarchy.parentIssue(row['id']! as String, record.id) == null)
        {...row, 'parentId': record.id}
      else
        row,
    original,
  ];
  return _LocalRecordChange.ready({...document, record.kind.name: restored});
}

bool _sameDeletionFields(Object? a, Object? b) {
  if (a == b) return true;
  if (a is List && b is List && a.length == b.length) {
    for (var i = 0; i < a.length; i++) {
      if (!_sameDeletionFields(a[i], b[i])) return false;
    }
    return true;
  }
  return a is Map &&
      b is Map &&
      a.length == b.length &&
      a.entries.every(
        (entry) =>
            b.containsKey(entry.key) &&
            _sameDeletionFields(entry.value, b[entry.key]),
      );
}
