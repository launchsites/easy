@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:easy/ai/ai_device_state.dart';
import 'package:easy/calendar_sources/internal_recurrence.dart';
import 'package:easy/capture/voice_recording.dart';
import 'package:easy/storage/attachment_store.dart';
import 'package:easy/storage/src/indexed_db_records.dart';
import 'package:easy/storage/src/indexed_db_workspace_store.dart';
import 'package:easy/storage/src/open_attachment_web.dart';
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

SharedPreferencesAsync _testPreferences() {
  final previous = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  return SharedPreferencesAsync();
}

void main() {
  test(
    'browser tabs add a calendar series atomically and replay one receipt',
    () async {
      final databaseName = _testDatabase();
      Future<WorkspaceStore> open() => openIndexedDbWorkspaceStore(
        readLegacy: () async => _note('Keep this note'),
        databaseName: databaseName,
      );
      final first = await open();
      final second = await open();
      addTearDown(first.close);
      addTearDown(second.close);
      final before = await first.read();
      final start = DateTime.utc(2026, 1, 6, 19);
      final end = DateTime.utc(2026, 1, 6, 20);
      final master = InternalRecurringEvent(
        id: 'weekly-boxing',
        event: InternalEventDraft.fromDates(
          title: 'Boxing',
          start: start,
          end: end,
          category: 'fitness',
        ),
        rule: InternalRecurrenceRule(
          frequency: InternalRecurrenceFrequency.weekly,
          weekdays: [DateTime.tuesday],
        ),
      );
      final series = WorkspaceMutation.addCalendarSeries({
        'id': master.id,
        'title': master.event.title,
        'start': start.toIso8601String(),
        'end': end.toIso8601String(),
        'category': master.event.category,
        'allDay': false,
      }, master.toJson());
      final task = WorkspaceMutation.addRecord(
        WorkspaceRecordCollection.tasks,
        {
          'id': 'another-tab',
          'title': 'Independent task',
          'category': 'personal',
          'done': false,
        },
      );
      await Future.wait([
        first.save(series, operationId: 'add-boxing'),
        second.save(task, operationId: 'add-task'),
      ]);
      final after = await second.read();
      expect(after.revision, before.revision + 2);
      final raw = jsonDecode(after.snapshot.workspaceJson) as Map;
      expect((raw['events'] as List).single['id'], master.id);
      expect(
        (raw[workspaceCalendarSeriesSection] as List).single,
        master.toJson(),
      );
      expect((raw['tasks'] as List).single['id'], 'another-tab');
      expect((raw['notes'] as List).single['body'], 'Keep this note');
      expect(
        (await second.save(series, operationId: 'add-boxing')).revision,
        after.revision,
      );
      await expectLater(
        first.save(series),
        throwsA(isA<WorkspaceStoreException>()),
      );
      expect(
        (await first.read()).snapshot.workspaceJson,
        after.snapshot.workspaceJson,
      );
    },
  );

  test('browser device ledger survives workspace restores and concurrent reservations', () async {
    final preferences = _testPreferences();
    final first = await AiDeviceState.open(preferences: preferences);
    addTearDown(first.close);
    final second = await AiDeviceState.open(preferences: preferences);
    addTearDown(second.close);
    final baseline = await first.read();
    expect(baseline, isNull);
    final results = await Future.wait([
      first.compareAndSwap(0, 'from first tab'),
      second.compareAndSwap(0, 'from second tab'),
    ]);
    final winner = results.whereType<int>().single;
    expect(results.where((result) => result == null), hasLength(1));
    final observed = await first.read();
    expect(observed?.revision, winner);
    expect((await second.read())?.value, observed?.value);

    final workspace = await openIndexedDbWorkspaceStore(
      readLegacy: () async => _note('initial workspace'),
      databaseName: _testDatabase(),
    );
    addTearDown(workspace.close);
    final backup = await workspace.previewBackup(
      await workspace.createBackup(),
    );
    await workspace.save(_change('edit'), expectedRevision: 1);
    await workspace.restoreBackup(backup, expectedRevision: 2);
    expect((await first.read())?.value, observed?.value);
    expect((await second.read())?.revision, winner);
  });

  test(
    'browser originals persist independently and verify content on read',
    () async {
      final databaseName = _testDatabase();
      Future<AttachmentStore> open() => openBrowserAttachmentStore(
        limits: const AttachmentLimits(
          maxPhotoBytes: 1024,
          maxAudioBytes: 8192,
        ),
        databaseName: databaseName,
      );
      final audio = VoiceSamples()..add(Uint8List(VoiceSamples.minimumBytes));
      final wav = audio.toWav();
      final id = sha256.convert(wav).toString();
      final jpeg = base64Decode('/9j/wAALCAABAAEBAREA/9k=');
      final first = await open();
      addTearDown(first.close);
      final uploaded = await first.putStream(
        Stream.fromIterable([wav.sublist(0, 1024), wav.sublist(1024)]),
        kind: AttachmentKind.audio,
        declaredMimeType: 'audio/wav',
        expectedContentId: id,
        expectedLength: wav.length,
      );
      final photo = await first.putBytes(jpeg, kind: AttachmentKind.photo);
      expect(uploaded.id, id);
      expect(photo.format, AttachmentFormat.jpeg);
      await first.close();

      final reopened = await open();
      addTearDown(reopened.close);
      expect((await reopened.read(uploaded.id)).bytes, orderedEquals(wav));
      expect((await reopened.read(photo.id)).bytes, orderedEquals(jpeg));
      await expectLater(
        reopened.putStream(
          Stream.value(Uint8List(8193)),
          kind: AttachmentKind.audio,
        ),
        throwsFormatException,
      );
      await expectLater(
        reopened.putBytes(jpeg, kind: AttachmentKind.audio),
        throwsFormatException,
      );
      final raw = await openIndexedDbRecords(databaseName);
      addTearDown(raw.close);
      final altered = Uint8List.fromList(wav)..[wav.length - 1] = 7;
      await raw.transact<void>((transaction) {
        transaction.putBytes(uploaded.id, altered);
        transaction.finish(null);
      }, write: true);
      await expectLater(
        reopened.read(uploaded.id),
        throwsA(isA<AttachmentStoreException>()),
      );
    },
  );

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
      final preferences = _testPreferences();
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
      final db = await openIndexedDbRecords(_testDatabase());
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

  test(
    'eight browser connections keep one winner and durable retries',
    () async {
      final databaseName = _testDatabase();
      final random = Random(624316);
      final stores = await Future.wait([
        for (var tab = 0; tab < 8; tab++)
          openIndexedDbWorkspaceStore(
            databaseName: databaseName,
            readLegacy: () async => _note('Starting workspace'),
          ),
      ]);
      addTearDown(() => Future.wait(stores.map((store) => store.close())));
      final first = stores.first;
      await first.nameHistoryPoint(
        'Before concurrent edits',
        expectedRevision: 1,
      );
      final successful = <(String, WorkspaceMutation)>[];

      for (var round = 0; round < 32; round++) {
        final order = List.generate(stores.length, (tab) => tab)
          ..shuffle(random);
        final previous = await first.read();
        final writes = [
          for (final tab in order)
            (
              'round-$round-tab-$tab',
              _change('Note body from round $round tab $tab'),
            ),
        ];
        final outcomes = await Future.wait([
          for (final (position, tab) in order.indexed)
            () async {
              final (operation, mutation) = writes[position];
              try {
                return await stores[tab].save(
                  mutation,
                  expectedRevision: previous.revision,
                  operationId: operation,
                );
              } on WorkspaceRevisionConflict catch (error) {
                return error;
              }
            }(),
        ]);
        final winner = outcomes.indexWhere(
          (result) => result is WorkspaceRevision,
        );
        expect(outcomes.whereType<WorkspaceRevision>(), hasLength(1));
        expect(outcomes.whereType<WorkspaceRevisionConflict>(), hasLength(7));
        final current = outcomes[winner] as WorkspaceRevision;
        expect(current.revision, previous.revision + 1);
        for (final conflict
            in outcomes.whereType<WorkspaceRevisionConflict>()) {
          expect(conflict.actual, current.revision);
        }
        successful.add(writes[winner]);
        final (operation, mutation) =
            successful[random.nextInt(successful.length)];
        final repeated = await stores[order.last].save(
          mutation,
          expectedRevision: 1,
          operationId: operation,
        );
        expect(repeated.revision, current.revision);
        expect(repeated.snapshot.workspaceJson, current.snapshot.workspaceJson);
      }

      final reopened = await openIndexedDbWorkspaceStore(
        databaseName: databaseName,
        readLegacy: () async =>
            fail('An existing browser workspace was reseeded.'),
      );
      addTearDown(reopened.close);
      final latest = await reopened.read();
      expect(latest.revision, 33);
      expect(
        (await reopened.listHistory()).last.name,
        'Before concurrent edits',
      );
      for (final store in stores) {
        expect(
          (await store.read()).snapshot.workspaceJson,
          latest.snapshot.workspaceJson,
        );
      }
      await expectLater(
        reopened.save(
          _change('different content'),
          operationId: successful.first.$1,
        ),
        throwsA(isA<WorkspaceStoreException>()),
      );
      expect((await reopened.read()).revision, 33);
    },
  );
}
