import 'dart:async';
import 'dart:convert';

import 'package:easy/main.dart';
import 'package:easy/record_editor.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/task_model.dart';
import 'package:easy/tasks/recurring_task.dart';
import 'package:easy/tasks/task_workspace_feed.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

const _key = 'easy.test.task-editor-save';
const _title = 'Prepare the studio handoff';
const _editedTitle = 'Prepare the final handoff';
const _notes = 'Pass the accessibility checklist to the studio.';
final _editor = find.byType(RecordEditor);
final _titleField = find
    .descendant(of: _editor, matching: find.byType(TextFormField))
    .first;
final _notesField = find.byKey(const ValueKey('task-notes'));

void main() {
  testWidgets('task record text fields opt out of browser autofill', (
    tester,
  ) async {
    await _open(tester);
    for (final field in [_titleField, _notesField]) {
      final input = find.descendant(
        of: field,
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(input).autofillHints, isNull);
    }
  });

  testWidgets(
    'a subtask insert retains its input through rejection and retry',
    (tester) async {
      final fixture = await _open(tester, addSubtask: true);
      await _draft(tester);
      final other = await _externalChange(fixture.store, {
        'other': {'title': 'Saved in the other window', 'futureField': true},
      });
      fixture.preferences.rejectWrite = true;

      await _press(tester, 'Add task');
      expect(_editor, findsOneWidget);
      expect(_fieldText(tester, _titleField), _editedTitle);
      expect(_fieldText(tester, _notesField), _notes);
      final rejected = await fixture.store.read();
      expect(rejected.revision, other.revision);
      expect(rejected.snapshot.workspaceJson, other.snapshot.workspaceJson);

      await _press(tester, 'Retry save');
      final saved = await fixture.store.read();
      expect(saved.revision, other.revision + 1);
      expect(_editor, findsNothing);
      expect(_rawTask(saved, 'target'), _rawTask(other, 'target'));
      expect(_rawTask(saved, 'other'), _rawTask(other, 'other'));
      final added = (_document(saved)['tasks'] as List).singleWhere(
        (task) => task['title'] == _editedTitle,
      );
      expect(added['parentId'], 'target');
      expect(added['notes'], _notes);
      expect(added['done'], isFalse);
    },
  );

  for (final action in ['completed', 'removed']) {
    testWidgets('a subtask cannot be saved under a $action parent', (
      tester,
    ) async {
      final fixture = await _open(tester, addSubtask: true);
      await _draft(tester);
      final before = await fixture.store.read();
      final document = _document(before);
      final tasks = (document['tasks'] as List).cast<Map<String, Object?>>();
      if (action == 'completed') {
        final parent = tasks.singleWhere((task) => task['id'] == 'target');
        parent['done'] = true;
        parent['completedAt'] = fixture.today.toUtc().toIso8601String();
      } else {
        tasks.removeWhere((task) => task['id'] == 'target');
      }
      final newer = await fixture.store.save(
        WorkspaceMutation.workspace(jsonEncode(document)),
        expectedRevision: before.revision,
      );

      await _press(tester, 'Add task');
      expect(_editor, findsOneWidget);
      expect(_fieldText(tester, _titleField), _editedTitle);
      expect(_fieldText(tester, _notesField), _notes);
      expect(
        find.bySemanticsLabel(
          'The selected parent is no longer available. Your text is still here.',
        ),
        findsOneWidget,
      );
      await _press(tester, 'Retry save');
      final rejected = await fixture.store.read();
      expect(rejected.revision, newer.revision);
      expect(rejected.snapshot.workspaceJson, newer.snapshot.workspaceJson);
    });
  }

  testWidgets('a rejected acknowledgement can replay an existing subtask', (
    tester,
  ) async {
    final fixture = await _open(tester, addSubtask: true);
    await _draft(tester);
    final before = await fixture.store.read();
    fixture.preferences.rejectAcknowledgement = true;
    await _press(tester, 'Add task');
    expect(_editor, findsOneWidget);
    final inserted = await fixture.store.read();
    expect(inserted.revision, before.revision + 1);
    final updated = await _externalChange(fixture.store, {
      'target': {
        'done': true,
        'completedAt': fixture.today.toUtc().toIso8601String(),
      },
    });

    await _press(tester, 'Retry save');
    expect(_editor, findsNothing);
    final replayed = await fixture.store.read();
    expect(replayed.revision, updated.revision);
    expect(replayed.snapshot.workspaceJson, updated.snapshot.workspaceJson);
    final saved = (_document(replayed)['tasks'] as List).singleWhere(
      (task) => task['title'] == _editedTitle,
    );
    expect(saved['parentId'], 'target');
    expect(saved['notes'], _notes);
  });

  testWidgets('a repeating task draft survives an unrelated save and retry', (
    tester,
  ) async {
    final fixture = await _open(tester, repeating: true);
    await _draft(tester);
    final newer = await _externalChange(fixture.store, {
      'other': {'title': 'The other task was saved', 'futureField': true},
    });
    final original = _readSeries(newer);
    final originalOccurrence = _firstOccurrence(original, fixture.today);
    fixture.preferences.rejectWrite = true;

    await _press(tester, 'Save changes');
    expect(_editor, findsOneWidget);
    expect(_fieldText(tester, _titleField), _editedTitle);
    expect(_fieldText(tester, _notesField), _notes);
    final failed = await fixture.store.read();
    expect(failed.revision, newer.revision);
    expect(failed.snapshot.workspaceJson, newer.snapshot.workspaceJson);

    await _press(tester, 'Retry save');
    final saved = await fixture.store.read();
    expect(saved.revision, newer.revision + 1);
    expect(_editor, findsNothing);
    expect(_rawTask(saved, 'target'), _rawTask(newer, 'target'));
    expect(_rawTask(saved, 'other'), _rawTask(newer, 'other'));
    final updated = _readSeries(saved);
    final occurrence = _firstOccurrence(updated, fixture.today);
    expect(occurrence.task.title, _editedTitle);
    expect(occurrence.task.notes, _notes);
    expect(occurrence.task.dueAt, originalOccurrence.task.dueAt);
    expect(occurrence.task.date, originalOccurrence.task.date);
    expect(updated.completions, isEmpty);

    await _press(tester, _editedTitle);
    await _press(tester, 'Edit');
    await _press(tester, 'Entire series');
    await tester.enterText(_titleField, 'Prepare the recurring handoff');
    await _press(tester, 'Save changes');
    final broad = await fixture.store.read();
    expect(broad.revision, saved.revision + 1);
    final revised = _readSeries(broad);
    expect(revised.toJson(), isNot(contains('edits')));
    expect(
      _firstOccurrence(revised, fixture.today).task.title,
      'Prepare the recurring handoff',
    );
  });

  testWidgets('a completed repeating occurrence keeps a stale draft open', (
    tester,
  ) async {
    final fixture = await _open(tester, repeating: true);
    await _draft(tester);
    final before = await fixture.store.read();
    final series = _readSeries(before);
    final completion = fixture.today.add(const Duration(hours: 10)).toUtc();
    final completed = series.complete(
      _firstOccurrence(series, fixture.today),
      at: completion,
    );
    final document = _document(before)
      ..[recurringTasksSection] = [completed.toJson()];
    final newer = await fixture.store.save(
      WorkspaceMutation.workspace(jsonEncode(document)),
      expectedRevision: before.revision,
    );

    await _press(tester, 'Save changes');
    expect(_editor, findsOneWidget);
    expect(_fieldText(tester, _titleField), _editedTitle);
    expect(_fieldText(tester, _notesField), _notes);
    expect(find.text('Retry save'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'This repeating task changed since you opened it. Your edits are still here.',
      ),
      findsOneWidget,
    );
    final after = await fixture.store.read();
    expect(after.revision, newer.revision);
    expect(after.snapshot.workspaceJson, newer.snapshot.workspaceJson);
    expect(_readSeries(after).completions.single.task.completedAt, completion);
  });

  testWidgets(
    'a task edit merges around saved completion, deadline, and unrelated edits',
    (tester) async {
      final fixture = await _open(tester);
      await _draft(tester);
      final before = await fixture.store.read();
      final deadline = DateUtils.addDaysToDate(
        fixture.today,
        2,
      ).add(const Duration(hours: 14));
      final completion = fixture.today.add(const Duration(hours: 9)).toUtc();
      final external = await _externalChange(fixture.store, {
        'target': {
          'done': true,
          'completedAt': completion.toIso8601String(),
          'date': dateOnly(deadline).toIso8601String(),
          'dueAt': deadline.toUtc().toIso8601String(),
        },
        'other': {
          'title': 'New title in the first window',
          'futureRecordField': {'keep': true},
        },
      });
      expect(external.revision, before.revision + 1);
      await _press(tester, 'Save changes');

      final saved = await fixture.store.read();
      expect(saved.revision, external.revision + 1);
      expect(_rawTask(saved, 'target'), {
        ..._rawTask(external, 'target'),
        'title': _editedTitle,
        'notes': _notes,
      });
      expect(_rawTask(saved, 'other'), _rawTask(external, 'other'));
      expect(_editor, findsNothing);
      expect(find.text('Reopen').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed regular task save keeps the editor and its draft through retry',
    (tester) async {
      final fixture = await _open(tester);
      await _draft(tester);
      final before = await fixture.store.read();
      final gate = fixture.preferences.blockWrite = Completer<void>();
      fixture.preferences.rejectWrite = true;
      await tester.tap(find.text('Save changes').hitTestable());
      await tester.pump();
      expect(_editor, findsOneWidget);
      expect(find.text('Saving…').hitTestable(), findsOneWidget);
      expect(_fieldText(tester, _titleField), _editedTitle);

      gate.complete();
      await tester.pumpAndSettle();
      final rejected = await fixture.store.read();
      expect(rejected.revision, before.revision);
      expect(rejected.snapshot.workspaceJson, before.snapshot.workspaceJson);
      expect(
        find.text('The task could not be saved. Your edits are still here.'),
        findsOneWidget,
      );
      expect(_fieldText(tester, _titleField), _editedTitle);
      expect(_fieldText(tester, _notesField), _notes);

      await tester.tap(find.byTooltip('Close').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Discard task edits?'), findsOneWidget);
      await _press(tester, 'Keep editing');
      expect(_fieldText(tester, _titleField), _editedTitle);
      await _press(tester, 'Retry save');
      final saved = await fixture.store.read();
      expect(saved.revision, before.revision + 1);
      expect(_rawTask(saved, 'target'), {
        ..._rawTask(before, 'target'),
        'title': _editedTitle,
        'notes': _notes,
      });
      expect(_editor, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('same-field approval can only replace the reviewed value', (
    tester,
  ) async {
    final fixture = await _open(tester);
    await _draft(tester);
    final competing = await _externalChange(fixture.store, {
      'target': {'title': 'First competing title'},
    });
    await _press(tester, 'Save changes');
    expect(_fieldText(tester, _titleField), _editedTitle);
    expect(_fieldText(tester, _notesField), _notes);
    expect((await fixture.store.read()).revision, competing.revision);
    final feedback = find.bySemanticsLabel(
      'Some fields changed in another window. Your edits are still here.',
    );
    expect(feedback, findsOneWidget);
    expect(
      tester
          .getSemantics(feedback)
          .getSemanticsData()
          .flagsCollection
          .isLiveRegion,
      isTrue,
    );

    await _press(tester, 'Review changes');
    expect(find.text('First competing title'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('First competing title')),
      findsOneWidget,
    );
    final newest = await _externalChange(fixture.store, {
      'target': {'title': 'Newer competing title', 'estimatedMinutes': 45},
      'other': {'notes': 'A second independent update'},
    });
    await _press(tester, 'Use my changes');
    expect(_editor, findsOneWidget);
    expect(_fieldText(tester, _titleField), _editedTitle);
    expect((await fixture.store.read()).revision, newest.revision);

    await _press(tester, 'Review changes');
    expect(find.text('Newer competing title'), findsOneWidget);
    await _press(tester, 'Keep editing');
    expect(_fieldText(tester, _notesField), _notes);
    await _press(tester, 'Review changes');
    await _press(tester, 'Use my changes');
    final merged = await fixture.store.read();
    expect(merged.revision, newest.revision + 1);
    expect(_rawTask(merged, 'target'), {
      ..._rawTask(newest, 'target'),
      'title': _editedTitle,
      'notes': _notes,
    });
    expect(_rawTask(merged, 'other'), _rawTask(newest, 'other'));
    expect(_editor, findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Future<
  ({WorkspaceStore store, _ControlledPreferences preferences, DateTime today})
>
_open(
  WidgetTester tester, {
  bool repeating = false,
  bool addSubtask = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final previous = SharedPreferencesAsyncPlatform.instance;
  final preferences = _ControlledPreferences();
  SharedPreferencesAsyncPlatform.instance = preferences;
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  final today = dateOnly(DateTime.now());
  final target = TaskItem(
    id: 'target',
    title: _title,
    date: DateUtils.addDaysToDate(today, -1),
    dueAt: today.add(const Duration(hours: 16)).toUtc(),
    category: 'work',
    notes: 'Original checklist.',
  );
  final fixture = WorkspaceData(
    events: [],
    notes: [],
    tasks: [
      target,
      const TaskItem(id: 'other', title: 'Contact supplier', category: 'work'),
    ],
    sections: {
      if (repeating)
        recurringTasksSection: [
          RecurringTaskSeries(
            id: target.id,
            task: target,
            startDate: today,
            rule: InternalRecurrenceRule(
              frequency: InternalRecurrenceFrequency.weekly,
              interval: 4,
            ),
          ).toJson(),
        ],
    },
  );
  late WorkspaceStore store;
  await tester.pumpWidget(
    EasyApp(
      openStore: ({required preferences, required readLegacy}) async =>
          store = await openPreferenceWorkspaceStore(
            preferences: preferences,
            key: _key,
            readLegacy: () async => WorkspaceSnapshot(
              workspaceJson: fixture.encode(),
              gymSessionJson: const [],
              workoutPlanJson: const [],
            ),
          ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Tasks').first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(_title).hitTestable());
  await tester.pumpAndSettle();
  await _press(tester, addSubtask ? 'Add subtask' : 'Edit');
  if (repeating) await _press(tester, 'This occurrence');
  expect(_editor, findsOneWidget);
  return (store: store, preferences: preferences, today: today);
}

Future<void> _draft(WidgetTester tester) async {
  await tester.enterText(_titleField, _editedTitle);
  await tester.ensureVisible(_notesField);
  await tester.enterText(_notesField, _notes);
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).hitTestable());
  await tester.pumpAndSettle();
}

String _fieldText(WidgetTester tester, Finder field) =>
    tester.widget<TextFormField>(field).controller!.text;

Map<String, Object?> _document(WorkspaceRevision revision) =>
    jsonDecode(revision.snapshot.workspaceJson) as Map<String, Object?>;

RecurringTaskSeries _readSeries(WorkspaceRevision revision) =>
    readTaskSeries(_document(revision)[recurringTasksSection]).single;

RecurringTaskOccurrence _firstOccurrence(
  RecurringTaskSeries series,
  DateTime day,
) => series
    .occurrences(windowStart: day, windowEnd: DateUtils.addDaysToDate(day, 1))
    .single;

Map<String, Object?> _rawTask(WorkspaceRevision revision, String id) =>
    (_document(revision)['tasks'] as List)
        .cast<Map<String, Object?>>()
        .singleWhere((task) => task['id'] == id);

Future<WorkspaceRevision> _externalChange(
  WorkspaceStore store,
  Map<String, Map<String, Object?>> changes,
) async {
  final before = await store.read();
  final data = _document(before);
  for (final task in (data['tasks'] as List).cast<Map<String, Object?>>()) {
    if (changes[task['id']] case final edits?) task.addAll(edits);
  }
  return store.save(
    WorkspaceMutation.workspace(jsonEncode(data)),
    expectedRevision: before.revision,
  );
}

final class _ControlledPreferences extends InMemorySharedPreferencesAsync {
  _ControlledPreferences() : super.empty();

  bool rejectWrite = false;
  bool rejectAcknowledgement = false;
  Completer<void>? blockWrite;

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async {
    if (key == _key) {
      if (blockWrite case final gate?) {
        blockWrite = null;
        await gate.future;
      }
      if (rejectWrite) {
        rejectWrite = false;
        throw StateError('Synthetic workspace write failure');
      }
      if (rejectAcknowledgement) {
        rejectAcknowledgement = false;
        await super.setString(key, value, options);
        throw StateError('Synthetic lost workspace acknowledgement');
      }
    }
    return super.setString(key, value, options);
  }
}
