import 'dart:async';
import 'dart:convert';

import 'package:easy/main.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

const _key = 'easy.test.record-deletion';
const _parentTitle = 'Prepare the studio';
const _receipts = 'localRecordDeletionReceipts';

void main() {
  testWidgets('reviewed deletion and undo use the latest independent edits', (
    tester,
  ) async {
    final fixture = await _openTasks(tester);
    final original = await fixture.store.read();
    await _reviewDeletion(tester);
    expect(find.textContaining('2 subtasks'), findsOneWidget);
    final first = await _externalChange(fixture.store, (tasks) {
      tasks.singleWhere((task) => task['id'] == 'other')['title'] =
          'Newest supplier task';
      tasks.singleWhere((task) => task['id'] == 'edited')['notes'] =
          'Updated in the other window';
    });

    await _confirmDelete(tester);
    final deleted = await fixture.store.read();
    expect(deleted.revision, first.revision + 1);
    expect(_task(deleted, 'parent'), isNull);
    expect(_task(deleted, 'other'), _task(first, 'other'));
    for (final child in ['stable', 'edited']) {
      expect(
        _task(deleted, child),
        {..._task(first, child)!}..remove('parentId'),
      );
    }
    expect(find.text('Task deleted'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);

    final second = await _externalChange(fixture.store, (tasks) {
      tasks.singleWhere((task) => task['id'] == 'edited')['notes'] =
          'Changed again after deletion';
    });
    await tester.tap(find.text('Undo').hitTestable());
    await tester.pumpAndSettle();
    final restored = await fixture.store.read();
    expect(restored.revision, second.revision + 1);
    expect(_task(restored, 'parent'), _task(original, 'parent'));
    expect(_task(restored, 'stable'), _task(original, 'stable'));
    expect(_task(restored, 'edited'), _task(second, 'edited'));
    expect(_task(restored, 'other'), _task(second, 'other'));
    expect(find.text('Task restored'), findsOneWidget);
  });

  for (final (name, change, message) in [
    (
      'changed target',
      (List<Map<String, Object?>> tasks) {
        tasks.singleWhere((task) => task['id'] == 'parent')['title'] =
            'New studio plan';
      },
      'This task changed. Review it again before deleting.',
    ),
    (
      'missing target',
      (List<Map<String, Object?>> tasks) {
        tasks.removeWhere((task) => task['id'] == 'parent');
      },
      'This task was already removed.',
    ),
    (
      'changed child membership',
      (List<Map<String, Object?>> tasks) {
        tasks.singleWhere((task) => task['id'] == 'other')['parentId'] =
            'parent';
      },
      'This task’s subtasks changed. Review it again before deleting.',
    ),
  ]) {
    testWidgets('$name never shows deletion success or Undo', (tester) async {
      final fixture = await _openTasks(tester);
      await _reviewDeletion(tester);
      final external = await _externalChange(fixture.store, change);
      await _confirmDelete(tester);
      final after = await fixture.store.read();
      expect(after.revision, external.revision);
      expect(after.snapshot.workspaceJson, external.snapshot.workspaceJson);
      expect(find.text(message), findsOneWidget);
      expect(find.text('Task deleted'), findsNothing);
      expect(find.text('Undo'), findsNothing);
    });
  }

  testWidgets('only the latest deletion of an identity can be undone', (
    tester,
  ) async {
    final fixture = await _openTasks(tester, olderReceipts: 140);
    await _reviewDeletion(tester);
    await _confirmDelete(tester);
    final originalDeletion = await fixture.store.read();
    final receipts = _workspace(originalDeletion)[_receipts] as Map;
    expect(receipts, hasLength(128));
    expect(receipts, contains('tasks/parent'));
    expect(receipts, isNot(contains('tasks/old-0')));
    final oldUndo = tester
        .widget<SnackBarAction>(find.widgetWithText(SnackBarAction, 'Undo'))
        .onPressed;

    await tester.tap(find.text('Call the supplier').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark done').hitTestable());
    await tester.pumpAndSettle();
    final independent = await fixture.store.read();
    expect(_task(independent, 'other')?['done'], true);
    expect(_workspace(independent)[_receipts], receipts);

    final replacement = _workspace(independent);
    (replacement[_receipts] as Map)['tasks/parent'] = 'another-deletion';
    final laterDeletion = await fixture.store.save(
      WorkspaceMutation.workspace(jsonEncode(replacement)),
      expectedRevision: independent.revision,
    );
    oldUndo();
    await tester.pumpAndSettle();
    final finalState = await fixture.store.read();
    expect(finalState.revision, laterDeletion.revision);
    expect(
      finalState.snapshot.workspaceJson,
      laterDeletion.snapshot.workspaceJson,
    );
    expect(_task(finalState, 'parent'), isNull);
    expect(find.textContaining('This task was deleted again.'), findsOneWidget);
    expect(find.text('Task restored'), findsNothing);
  });

  testWidgets('delete and undo report storage rejection and can retry', (
    tester,
  ) async {
    final fixture = await _openTasks(tester);
    final before = await fixture.store.read();
    await _reviewDeletion(tester);
    final gate = fixture.preferences.blockWrite = Completer<void>();
    fixture.preferences.rejectNext = true;
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Task deleted'), findsNothing);
    expect(find.text('Undo'), findsNothing);
    expect(find.text(_parentTitle, skipOffstage: false), findsWidgets);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('The task could not be deleted.'), findsOneWidget);
    expect(find.text('Task deleted'), findsNothing);
    expect(find.text('Undo'), findsNothing);
    expect(find.text(_parentTitle).hitTestable(), findsWidgets);
    expect(
      (await fixture.store.read()).snapshot.workspaceJson,
      before.snapshot.workspaceJson,
    );
    await tester.tap(find.text('Retry').hitTestable());
    await tester.pumpAndSettle();
    final deleted = await fixture.store.read();
    expect(deleted.revision, before.revision + 1);
    expect(_task(deleted, 'parent'), isNull);
    expect(find.text('Task deleted'), findsOneWidget);

    fixture.preferences.rejectNext = true;
    await tester.tap(find.text('Undo').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('The task could not be restored.'), findsOneWidget);
    expect(find.text('Task restored'), findsNothing);
    expect(
      (await fixture.store.read()).snapshot.workspaceJson,
      deleted.snapshot.workspaceJson,
    );
    await tester.tap(find.text('Retry').hitTestable());
    await tester.pumpAndSettle();
    final restored = await fixture.store.read();
    expect(restored.revision, deleted.revision + 1);
    expect(_task(restored, 'parent'), _task(before, 'parent'));
    expect(find.text('Task restored'), findsOneWidget);
  });
}

Future<({WorkspaceStore store, _ControlledPreferences preferences})> _openTasks(
  WidgetTester tester, {
  int olderReceipts = 0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final platform = SharedPreferencesAsyncPlatform.instance;
  final controlled = _ControlledPreferences();
  SharedPreferencesAsyncPlatform.instance = controlled;
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
  final workspace = jsonEncode({
    if (olderReceipts > 0)
      _receipts: {
        for (var index = 0; index < olderReceipts; index++)
          'tasks/old-$index': 'old-receipt-$index',
      },
    'tasks': [
      {
        'id': 'parent',
        'title': _parentTitle,
        'category': 'work',
        'date': null,
        'done': false,
        'futureField': {'keep': true},
      },
      for (final (id, title) in [
        ('stable', 'Confirm supplies'),
        ('edited', 'Confirm the room'),
        ('other', 'Call the supplier'),
      ])
        {
          'id': id,
          'title': title,
          'category': 'work',
          'date': null,
          'done': false,
          if (id != 'other') 'parentId': 'parent',
          if (id == 'stable') 'futureField': [1, 2],
        },
    ],
    'events': [],
    'notes': [],
  });
  late WorkspaceStore store;
  await tester.pumpWidget(
    EasyApp(
      openStore: ({required preferences, required readLegacy}) async =>
          store = await openPreferenceWorkspaceStore(
            preferences: preferences,
            key: _key,
            readLegacy: () async => WorkspaceSnapshot(
              workspaceJson: workspace,
              gymSessionJson: const [],
              workoutPlanJson: const [],
            ),
          ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Tasks').first);
  await tester.pumpAndSettle();
  return (store: store, preferences: controlled);
}

Future<void> _reviewDeletion(WidgetTester tester) async {
  await tester.tap(find.text(_parentTitle).hitTestable());
  await tester.pumpAndSettle();
  await tester.tap(find.text('Delete').hitTestable());
  await tester.pumpAndSettle();
  expect(find.text('Delete task?'), findsOneWidget);
}

Future<void> _confirmDelete(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
  await tester.pumpAndSettle();
}

Map<String, Object?>? _task(WorkspaceRevision revision, String id) {
  final data = _workspace(revision);
  return (data['tasks'] as List)
      .cast<Map<String, Object?>>()
      .where((task) => task['id'] == id)
      .firstOrNull;
}

Map<String, Object?> _workspace(WorkspaceRevision revision) =>
    jsonDecode(revision.snapshot.workspaceJson) as Map<String, Object?>;

Future<WorkspaceRevision> _externalChange(
  WorkspaceStore store,
  void Function(List<Map<String, Object?>> tasks) edit,
) async {
  final before = await store.read();
  final workspace = jsonDecode(before.snapshot.workspaceJson) as Map;
  edit((workspace['tasks'] as List).cast<Map<String, Object?>>());
  return store.save(
    WorkspaceMutation.workspace(jsonEncode(workspace)),
    expectedRevision: before.revision,
  );
}

final class _ControlledPreferences extends InMemorySharedPreferencesAsync {
  _ControlledPreferences() : super.empty();

  Completer<void>? blockWrite;
  var rejectNext = false;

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
      if (rejectNext) {
        rejectNext = false;
        throw StateError('Synthetic workspace quota');
      }
    }
    return super.setString(key, value, options);
  }
}
