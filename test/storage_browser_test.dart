@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';

import 'package:easy/storage/src/indexed_db_strings.dart';
import 'package:easy/storage/src/indexed_db_workspace_store.dart';
import 'package:easy/storage/src/preference_store.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

var _databaseSequence = 0;

String _testDatabase() =>
    'easy.workspace.test.${DateTime.now().microsecondsSinceEpoch}.${_databaseSequence++}';

WorkspaceSnapshot _note(String body) => WorkspaceSnapshot(
  workspaceJson: jsonEncode({
    'events': [],
    'tasks': [],
    'notes': [
      {
        'id': 'note-1',
        'title': 'Field notes',
        'body': body,
        'updated': '2026-11-30T17:00:00Z',
      },
    ],
  }),
  gymSessionJson: [],
  workoutPlanJson: [],
);

WorkspaceMutation _change(String body) =>
    WorkspaceMutation.workspace(_note(body).workspaceJson);

void main() {
  test(
    'two connections migrate once and reject competing stale writes',
    () async {
      final databaseName = _testDatabase();
      final importing = Completer<void>();
      final release = Completer<void>();
      final firstOpen = openIndexedDbWorkspaceStore(
        databaseName: databaseName,
        readLegacy: () async {
          importing.complete();
          await release.future;
          return _note('outdated candidate');
        },
      );
      await importing.future;
      final second = await openIndexedDbWorkspaceStore(
        databaseName: databaseName,
        readLegacy: () async => _note('newer candidate'),
      );
      addTearDown(second.close);
      release.complete();
      final first = await firstOpen;
      addTearDown(first.close);
      expect(
        (await first.read()).snapshot.workspaceJson,
        _note('newer candidate').workspaceJson,
      );

      Future<Object> save(WorkspaceStore store, String body) async {
        try {
          return await store.save(_change(body), expectedRevision: 1);
        } on WorkspaceRevisionConflict catch (error) {
          return error;
        }
      }

      final outcomes = await Future.wait([
        save(first, 'edit from first tab'),
        save(second, 'edit from second tab'),
      ]);
      final winner = outcomes.whereType<WorkspaceRevision>().single;
      final conflict = outcomes.whereType<WorkspaceRevisionConflict>().single;
      expect(winner.revision, 2);
      expect(conflict.expected, 1);
      expect(conflict.actual, 2);
      expect(
        (await first.read()).snapshot.workspaceJson,
        winner.snapshot.workspaceJson,
      );
      expect(
        (await second.read()).snapshot.workspaceJson,
        winner.snapshot.workspaceJson,
      );
      expect((await first.listHistory()).map((point) => point.revision), [
        2,
        1,
      ]);
    },
  );

  test(
    'legacy migration retains the revision, idempotency, and restore backup',
    () async {
      final originalPreferences = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(
        () => SharedPreferencesAsyncPlatform.instance = originalPreferences,
      );
      final preferences = SharedPreferencesAsync();
      final legacy = await openPreferenceWorkspaceStore(
        preferences: preferences,
        readLegacy: () async => _note('first note'),
      );
      final original = await legacy.previewBackup(await legacy.createBackup());
      await legacy.save(_change('from old browser'), expectedRevision: 1);
      await legacy.restoreBackup(
        original,
        expectedRevision: 2,
        operationId: 'pinned-restore',
      );
      final beforeMigration = await preferences.getString('easy.storage.v2');
      await legacy.close();
      final databaseName = _testDatabase();
      final store = await openIndexedDbWorkspaceStore(
        databaseName: databaseName,
        readPreferences: () => readPreferenceWorkspaceForMigration(preferences),
        readLegacy: () async =>
            fail('Migration ignored the older browser workspace.'),
      );
      expect((await store.read()).revision, 3);
      final recovery = await store.previewBackup(
        (await store.readRecoveryBackup())!,
      );
      expect(
        recovery.snapshot.workspaceJson,
        _note('from old browser').workspaceJson,
      );
      final latest = await store.save(
        _change('after migration'),
        expectedRevision: 3,
      );
      final repeated = await store.restoreBackup(
        original,
        expectedRevision: 2,
        operationId: 'pinned-restore',
      );
      expect(repeated.revision, latest.revision);
      expect(repeated.snapshot.workspaceJson, latest.snapshot.workspaceJson);
      await store.close();

      final reopened = await openIndexedDbWorkspaceStore(
        databaseName: databaseName,
        readPreferences: () async => fail('Migration was repeated.'),
        readLegacy: () async => fail('Migration was repeated.'),
      );
      addTearDown(reopened.close);
      expect(
        (await reopened.read()).snapshot.workspaceJson,
        latest.snapshot.workspaceJson,
      );
      expect(await preferences.getString('easy.storage.v2'), beforeMigration);
    },
  );

  test(
    'named checkpoints survive pruning and selected Notes recovery is atomic',
    () async {
      final store = await openIndexedDbWorkspaceStore(
        databaseName: _testDatabase(),
        readLegacy: () async => _note('protect this version'),
      );
      addTearDown(store.close);
      await store.nameHistoryPoint('Before editing', expectedRevision: 1);
      for (var revision = 1; revision <= 19; revision++) {
        await store.save(
          _change('draft ${revision + 1}'),
          expectedRevision: revision,
        );
      }
      final points = await store.listHistory();
      expect(points.last.name, 'Before editing');
      expect(points.length, 18);
      final diff = await store.diffHistoryPoint(1, expectedRevision: 20);
      final record = diff.changes.single;
      expect(record.key, (id: 'note-1', kind: WorkspaceHistoryRecordKind.note));
      expect(record.reversion, WorkspaceHistoryReversion.restorePrevious);
      final preview = await store.previewHistorySelection(
        sourceRevision: 1,
        expectedRevision: 20,
        records: {record.key},
      );
      final committed = await store.restoreBackup(
        preview.backup,
        expectedRevision: preview.expectedRevision,
      );
      expect(
        committed.snapshot.workspaceJson,
        _note('protect this version').workspaceJson,
      );
      final recovery = await store.previewBackup(
        (await store.readRecoveryBackup())!,
      );
      expect(recovery.snapshot.workspaceJson, _note('draft 20').workspaceJson);
    },
  );

  test(
    'an aborted IndexedDB write does not leave any partial values',
    () async {
      final db = await openIndexedDbStrings(_testDatabase());
      addTearDown(db.close);
      await db.transact<void>((transaction) {
        transaction.put('original', 'present');
        transaction.finish(null);
      }, write: true);
      final failure = StateError('simulated interruption before commit');
      await expectLater(
        db.transact<void>((transaction) {
          transaction.get('original', (_) {
            transaction.delete('original');
            transaction.put('partial', 'do not commit');
            throw failure;
          });
        }, write: true),
        throwsA(same(failure)),
      );
      for (final (key, expected) in [
        ('original', 'present'),
        ('partial', null),
      ]) {
        final value = await db.transact<String?>((transaction) {
          transaction.get(key, transaction.finish);
        });
        expect(value, expected);
      }
    },
  );
}
