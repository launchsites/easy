@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:easy/storage/src/indexed_db_records.dart';
import 'package:easy/storage/src/indexed_db_workspace_store.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/sync/manual_sync_contracts.dart';
import 'package:easy/sync/manual_sync_installation.dart';
import 'package:easy/sync/manual_sync_workspace.dart';
import 'package:easy/sync/src/browser_sync_storage.dart';
import 'package:easy/sync/workspace_manual_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _note = (kind: SyncRecordKind.note, id: 'shared-note');
const _password = 'river fox meadow rhythm 12';
var _profileCounter = 0;

String _profile() =>
    'test.${DateTime.now().microsecondsSinceEpoch}.${_profileCounter++}';

WorkspaceSnapshot _workspace({String? body}) => WorkspaceSnapshot(
  workspaceJson: jsonEncode({
    'tasks': [],
    'events': [],
    'notes': [
      if (body != null)
        {
          'id': _note.id,
          'title': 'Portable note',
          'body': body,
          'updated': '2026-11-30T06:00:00.000Z',
        },
    ],
  }),
  gymSessionJson: const [],
  workoutPlanJson: const [],
);

Future<void> _pair(
  ManualSyncWorkspace source,
  ManualSyncWorkspace target,
) async {
  final invite = await source.createInvitation();
  final reply = await target.respond(invite.code);
  final offer = await invite.receiveResponse(reply.code);
  final sourceApproval = await offer.confirmComparison(
    reply.review.comparisonCode,
  );
  final targetApproval = await reply.review.confirmComparison(
    offer.comparisonCode,
  );
  final sourcePair = await offer.finish(targetApproval);
  final targetPair = await reply.review.finish(sourceApproval);
  try {
    await source.approvePair(sourcePair, expectedRevision: 0);
    await target.approvePair(targetPair, expectedRevision: 0);
  } finally {
    sourcePair.discard();
    targetPair.discard();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  });

  ManualSyncInstallation installation(
    String profile, {
    String password = _password,
  }) {
    final installation = ManualSyncInstallation.withPassphrase(
      preferences: SharedPreferencesAsync(),
      databasePath: profile,
      unlock: (forSetup, {filePath}) => openSyncPasswordVault(
        passphrase: password,
        filePath: filePath ?? profile,
        createIfMissing: forSetup,
      ),
    );
    addTearDown(installation.close);
    return installation;
  }

  test(
    'two protected browser profiles pair, review, and reopen a bundle',
    () async {
      final left = _profile();
      final right = _profile();
      final sourceInstall = installation(left);
      final targetInstall = installation(right);
      expect(await sourceInstall.openConfigured(), isNull);
      final source = await sourceInstall.enable(null);
      final target = await targetInstall.enable(source.workspaceId);
      await _pair(source, target);
      final sourceStore = await openIndexedDbWorkspaceStore(
        databaseName: _profile(),
        readLegacy: () async =>
            _workspace(body: 'A note that stays readable offline'),
      );
      final targetDatabase = _profile();
      Future<WorkspaceHistoryStore> openTarget() => openIndexedDbWorkspaceStore(
        databaseName: targetDatabase,
        readLegacy: () async => _workspace(),
      );
      final targetStore = await openTarget();
      addTearDown(sourceStore.close);
      addTearDown(targetStore.close);
      final outgoing = WorkspaceManualSyncProjector(store: sourceStore);
      final incoming = WorkspaceManualSyncProjector(store: targetStore);
      await outgoing.stageOutgoing(
        await outgoing.previewOutgoing(sync: source),
        selected: {_note},
      );
      final bundle = (await source.exportFor(target.device.fingerprint))!;
      final checked = await target.previewIncoming(
        bytes: bundle.bytes,
        senderId: source.device.fingerprint,
      );
      expect(await target.readRecord(_note), isNull);
      final journal = await target.commitIncoming(checked);
      expect(
        (await targetStore.read()).snapshot.workspaceJson,
        _workspace().workspaceJson,
      );
      final review = await incoming.previewIncoming(
        sync: target,
        imported: checked,
        committed: journal,
      );
      expect(review.records.single.action, ManualSyncProjectionAction.add);
      final otherTab = await openTarget();
      addTearDown(otherTab.close);
      final concurrentEdit = _workspace(
        body: 'Local edit after opening review',
      );
      await otherTab.save(
        WorkspaceMutation.workspace(concurrentEdit.workspaceJson),
        expectedRevision: (await otherTab.read()).revision,
      );
      await expectLater(
        incoming.applyIncoming(review, selected: {_note}),
        throwsA(isA<WorkspaceRevisionConflict>()),
      );
      expect(
        (await targetStore.read()).snapshot.workspaceJson,
        concurrentEdit.workspaceJson,
      );
      final freshReview = await incoming.previewIncoming(
        sync: target,
        imported: checked,
        committed: journal,
      );
      expect(
        freshReview.records.single.action,
        ManualSyncProjectionAction.update,
      );
      final loaded = await incoming.applyIncoming(
        freshReview,
        selected: {_note},
      );
      expect(
        loaded.snapshot.workspaceJson,
        contains('A note that stays readable offline'),
      );
      expect(
        (await targetStore.previewBackup(
          (await targetStore.readRecoveryBackup())!,
        )).snapshot.workspaceJson,
        concurrentEdit.workspaceJson,
      );

      final identity = target.device.fingerprint;
      final workspaceId = target.workspaceId;
      await targetInstall.close();
      await expectLater(
        installation(right, password: 'wrong vault unlock').openConfigured(),
        throwsA(isA<SyncVaultException>()),
      );
      final reopened = (await installation(right).openConfigured())!;
      expect(reopened.device.fingerprint, identity);
      expect(reopened.workspaceId, workspaceId);
      final replay = await reopened.previewIncoming(
        bytes: bundle.bytes,
        senderId: source.device.fingerprint,
      );
      expect(replay.changeCount, 0);
      expect(replay.duplicateCount, 1);
      expect(
        (await reopened.commitIncoming(replay)).revision,
        journal.revision,
      );
      expect(
        await source.exportFor(
          identity,
          peerProgress: await reopened.progressFor(source.device.fingerprint),
        ),
        isNull,
      );

      final records = await openIndexedDbRecords(browserSyncDatabase(right));
      addTearDown(records.close);
      final stored = (await records.transact<Uint8List?>((transaction) {
        transaction.getBytes('credentials', transaction.finish);
      }))!;
      expect(stored.length, greaterThan(45));
      expect(String.fromCharCodes(stored), isNot(contains(_password)));
      expect(String.fromCharCodes(stored), isNot(contains('easy.sync.v1.')));
    },
  );

  test('concurrent browser connections allow one journal revision and hold review locks', () async {
    final profile = _profile();
    final first = await installation(profile).enable(null);
    final second = (await installation(profile).openConfigured())!;
    final base = (await first.status()).revision;
    Future<Object> edit(ManualSyncWorkspace target, String title) async {
      try {
        return await target.writeLocalChange(
          record: _note,
          kind: SyncChangeKind.patch,
          expectedRevision: base,
          fields: {'title': title},
        );
      } on SyncJournalRevisionConflict catch (error) {
        return error;
      }
    }

    final competing = await Future.wait([
      edit(first, 'First window'),
      edit(second, 'Second window'),
    ]);
    expect(competing.whereType<SyncJournalStatus>(), hasLength(1));
    expect(competing.whereType<SyncJournalRevisionConflict>(), hasLength(1));
    expect((await first.status()).revision, base + 1);
    expect(
      (await first.readRecord(_note))!.fields['title']!.single.value,
      (await second.readRecord(_note))!.fields['title']!.single.value,
    );

    final entered = Completer<void>();
    final release = Completer<void>();
    final held = first.applyAtRevision<void>(base + 1, () async {
      entered.complete();
      await release.future;
      throw const WorkspaceStoreException('Interrupted workspace commit.');
    });
    final interrupted = expectLater(
      held,
      throwsA(isA<WorkspaceStoreException>()),
    );
    await entered.future;
    var finished = false;
    final queued = second
        .writeLocalChange(
          record: _note,
          kind: SyncChangeKind.patch,
          expectedRevision: base + 1,
          fields: {'title': 'After the review'},
        )
        .then((state) {
          finished = true;
          return state;
        });
    await Future<void>.delayed(const Duration(milliseconds: 75));
    expect(finished, isFalse);
    release.complete();
    await interrupted;
    expect((await queued).revision, base + 2);
    expect((await first.status()).revision, base + 2);
  });

  test(
    'a retired browser installation cannot export, apply or revoke',
    () async {
      final profile = _profile();
      final old = installation(profile);
      final retired = await old.enable(null);
      final peer = await installation(_profile()).enable(retired.workspaceId);
      await _pair(peer, retired);
      final origin = await openIndexedDbWorkspaceStore(
        databaseName: 'easy.test.$profile.peer',
        readLegacy: () async =>
            _workspace(body: 'Incoming change from the retired workspace'),
      );
      addTearDown(origin.close);
      final outgoing = WorkspaceManualSyncProjector(store: origin);
      await outgoing.stageOutgoing(
        await outgoing.previewOutgoing(sync: peer),
        selected: {_note},
      );
      final peerId = peer.device.fingerprint;
      final bundle = (await peer.exportFor(retired.device.fingerprint))!;
      final received = await retired.previewIncoming(
        bytes: bundle.bytes,
        senderId: peerId,
      );
      final committed = await retired.commitIncoming(received);
      final store = await openIndexedDbWorkspaceStore(
        databaseName: 'easy.test.$profile.retirement',
        readLegacy: () async => _workspace(),
      );
      addTearDown(store.close);
      var applied = 0;
      final projector = WorkspaceManualSyncProjector(
        store: store,
        onRestored: (_) async => applied++,
      );
      final reviewed = await projector.previewIncoming(
        sync: retired,
        imported: received,
        committed: committed,
      );
      expect(reviewed.records.single.selectable, isTrue);
      final revoke = await retired.reviewRevocation(peerId);
      final replacement = installation(profile);
      final fresh = await replacement.replace(
        await replacement.reviewReplacement(),
      );
      final stale = throwsA(isA<SyncVaultException>());
      final before = await store.read();
      await expectLater(
        projector.applyIncoming(reviewed, selected: {_note}),
        stale,
      );
      expect((await store.read()).revision, before.revision);
      final late = await store.save(
        WorkspaceMutation.workspace(
          _workspace(body: 'Independent edit').workspaceJson,
        ),
      );
      await expectLater(
        projector.applyIncoming(reviewed, selected: {_note}),
        stale,
      );
      await expectLater(retired.exportFor(peerId), stale);
      await expectLater(retired.confirmRevocation(revoke), stale);
      await expectLater(retired.retryRevocationCleanup(revoke), stale);
      expect(
        (await store.read()).snapshot.workspaceJson,
        late.snapshot.workspaceJson,
      );
      expect(await store.readRecoveryBackup(), isNull);
      expect(applied, 0);
      expect((await fresh.status()).revision, 0);

      // Losing just the active pointer after the browser's atomic publication
      // must keep the old browser vault and journal retired.
      final config = await openIndexedDbRecords(browserSyncDatabase(profile));
      addTearDown(config.close);
      await config.transact<void>((transaction) {
        transaction.delete('active-profile');
        transaction.finish(null);
      }, write: true);
      await expectLater(
        installation(profile).openConfigured(),
        throwsA(
          isA<SyncVaultException>().having(
            (error) => error.replacementAvailable,
            'can replace',
            true,
          ),
        ),
      );
      await expectLater(retired.exportFor(peerId), stale);
    },
  );

  test(
    'a damaged saved browser journal fails closed after reopening',
    () async {
      final profile = _profile();
      final initial = installation(profile);
      final sync = await initial.enable(null);
      await sync.writeLocalChange(
        record: _note,
        kind: SyncChangeKind.patch,
        fields: {'body': 'Original browser journal'},
      );
      final entry = 'journal/${sync.workspaceId.value}/entry/1';
      await initial.close();
      final records = await openIndexedDbRecords(browserSyncDatabase(profile));
      addTearDown(records.close);
      await records.transact<void>((transaction) {
        transaction.getBytes(entry, (bytes) {
          bytes![bytes.length - 1] ^= 1;
          transaction.putBytes(entry, bytes);
          transaction.finish(null);
        });
      }, write: true);
      await expectLater(
        installation(profile).openConfigured(),
        throwsA(isA<SyncJournalException>()),
      );
    },
  );

  test('browser setup cannot recreate a lost journal under the old key', () async {
    final profile = _profile();
    final initial = installation(profile);
    final sync = await initial.enable(null);
    await sync.writeLocalChange(
      record: _note,
      kind: SyncChangeKind.patch,
      fields: {'body': 'Previously signed browser note'},
    );
    final id = sync.workspaceId;
    final head = 'journal/${id.value}/head';
    final entry = 'journal/${id.value}/entry/1';
    await initial.close();

    final records = await openIndexedDbRecords(browserSyncDatabase(profile));
    addTearDown(records.close);
    final prior = (await records.transact<Uint8List?>((transaction) {
      transaction.getBytes('credentials', transaction.finish);
    }))!;
    // Simulate a partial origin restore where only the encrypted vault remains.
    await records.transact<void>((transaction) {
      transaction.delete('installation');
      transaction.delete(head);
      transaction.delete(entry);
      transaction.finish(null);
    }, write: true);
    final recovery = installation(profile);
    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        recovery.enable(id),
        throwsA(isA<SyncJournalException>()),
      );
      expect(
        await records.transact<String?>((transaction) {
          transaction.get('installation', transaction.finish);
        }),
        isNull,
      );
      expect(
        await records.transact<Uint8List?>((transaction) {
          transaction.getBytes(head, transaction.finish);
        }),
        isNull,
      );
      expect(
        await records.transact<Uint8List?>((transaction) {
          transaction.getBytes('credentials', transaction.finish);
        }),
        prior,
      );
    }
  });
}
