import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy/storage/workspace_store.dart';
import 'package:easy/sync/manual_sync_installation.dart';
import 'package:easy/sync/manual_sync_page.dart';
import 'package:easy/sync/manual_sync_workspace.dart';
import 'package:easy/sync/sync_folder_exchange.dart';
import 'package:easy/ui_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _conflictNote = (kind: SyncRecordKind.note, id: 'conflict');
const _newNote = (kind: SyncRecordKind.note, id: 'added');

void main() {
  late Directory temporary;
  final sessions = <ManualSyncWorkspace>[];

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('easy-manual-sync-page-');
  });

  tearDown(() async {
    await Future.wait(sessions.map((session) => session.close()));
    sessions.clear();
    await temporary.delete(recursive: true);
  });

  Future<ManualSyncWorkspace> workspace(
    String name, {
    SyncWorkspaceId? workspaceId,
  }) async {
    final session = await ManualSyncWorkspace.create(
      credentials: SyncDeviceCredentials(_MemoryVault()),
      workspaceId: workspaceId,
      databasePath: temporary.uri.resolve('$name.db').toFilePath(),
    );
    sessions.add(session);
    return session;
  }

  Future<void> makePair(
    ManualSyncWorkspace inviter,
    ManualSyncWorkspace responder,
  ) async {
    final offer = await inviter.createInvitation();
    final response = await responder.respond(offer.code);
    final inviteReview = await offer.receiveResponse(response.code);
    final yes1 = await inviteReview.confirmComparison(
      response.review.comparisonCode,
    );
    final yes2 = await response.review.confirmComparison(
      inviteReview.comparisonCode,
    );
    await inviter.approvePair(
      await inviteReview.finish(yes2),
      expectedRevision: 0,
    );
    await responder.approvePair(
      await response.review.finish(yes1),
      expectedRevision: 0,
    );
  }

  Future<void> screen(
    WidgetTester tester,
    ManualSyncPageHost host, {
    ManualSyncProjector? projector,
    double width = 320,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 620);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: easyTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.35)),
          child: child!,
        ),
        home: ManualSyncPage(host: host, projector: projector),
      ),
    );
  }

  testWidgets('a missing device key offers reviewed replacement', (
    tester,
  ) async {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    final missingWorkspace = SyncWorkspaceId.generate();
    final marker = File.fromUri(temporary.uri.resolve('installation.json'));
    final active = File.fromUri(temporary.uri.resolve('active-profile.json'));
    final (installation, reviewed, failure) = (await tester.runAsync(() async {
      await marker.writeAsString(jsonEncode([1, missingWorkspace.value, true]));
      final installation = ManualSyncInstallation(
        preferences: SharedPreferencesAsync(),
        credentials: SyncDeviceCredentials(_MemoryVault()),
        databasePath: temporary.uri.resolve('device.db').toFilePath(),
      );
      final review = await installation.reviewReplacement();
      try {
        await installation.openConfigured();
      } on SyncVaultException catch (failure) {
        return (installation, review, failure);
      }
      throw StateError('Expected a missing device key.');
    }))!;
    addTearDown(installation.close);
    Future<ManualSyncWorkspace> Function()? activate;
    final result = Completer<ManualSyncWorkspace>();
    await screen(
      tester,
      ManualSyncPageHost(
        openConfigured: () async => throw failure,
        enable: (_) => throw StateError('Use replacement when confirmed.'),
        reviewReplacement: () async => reviewed,
        replaceInstallation: (review, {joinWorkspace}) {
          activate = () =>
              installation.replace(review, joinWorkspace: joinWorkspace);
          return result.future;
        },
        copyToken: (_) async {},
        pasteToken: () async => null,
        pickBundle: () async => null,
        saveBundle: (_, _) async {},
      ),
    );
    await _tap(tester, 'Replace sync installation');
    await _waitFor(tester, find.text('Replace sync installation?'));
    expect(find.text('Replace sync installation?'), findsOneWidget);
    expect(activate, isNull);
    expect(active.existsSync(), isFalse);
    await _tap(tester, 'Cancel');
    expect(activate, isNull);
    expect(active.existsSync(), isFalse);
    await _tap(tester, 'Replace sync installation');
    await _tap(tester, 'Create replacement');
    expect(activate, isNotNull);
    result.complete((await tester.runAsync(activate!))!);
    await _waitFor(tester, find.text('Pair a device'));
    expect(active.existsSync(), isTrue);
    await tester.scrollUntilVisible(
      find.text('Move to another sync workspace'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Move to another sync workspace'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'enable and compare codes deliberately establish a device pairing on a narrow screen',
    (tester) async {
      final pair = (await tester.runAsync(() async {
        final local = await workspace('local');
        return (
          local,
          await workspace('other', workspaceId: local.workspaceId),
        );
      }))!;
      final (local, other) = pair;
      ManualSyncWorkspace? configured;
      var enables = 0;
      final copied = <String>[];
      String? paste;
      await screen(
        tester,
        ManualSyncPageHost(
          openConfigured: () async => configured,
          enable: (requested) async {
            expect(requested, isNull);
            enables++;
            return configured = local;
          },
          copyToken: (code) async => copied.add(code),
          pasteToken: () async => paste,
          pickBundle: () async =>
              throw StateError('Pairing does not import a workspace bundle.'),
          saveBundle: (_, _) async =>
              throw StateError('Pairing does not save a workspace bundle.'),
        ),
      );
      await _waitFor(tester, find.text('Enable manual sync'));
      expect(enables, 0);
      expect(copied, isEmpty);
      await _tap(tester, 'Enable manual sync');
      await _waitFor(tester, find.text('Pair a device'));
      expect(enables, 1);
      await _tap(tester, 'Pair a device');
      await _tap(tester, 'Create invitation');
      await _tap(tester, 'Copy invitation');
      expect(copied, hasLength(1));
      final reply = (await tester.runAsync(
        () => other.respond(copied.single),
      ))!;
      paste = reply.code;
      await _tap(tester, 'Enter response');
      await _tap(tester, 'Paste from clipboard');
      await _tap(tester, 'Continue');
      await _waitFor(tester, find.text('Compare both screens'));
      final comparison = reply.review.comparisonCode;
      expect(find.text(comparison), findsOneWidget);
      await _tap(tester, 'Compare codes');
      await tester.enterText(find.byType(TextField), comparison);
      await _tap(tester, 'Confirm code');
      await _tap(tester, 'Copy approval');
      expect(copied, hasLength(2));
      paste = (await tester.runAsync(() async {
        final acceptance = await reply.review.confirmComparison(comparison);
        await other.approvePair(
          await reply.review.finish(copied.last),
          expectedRevision: 0,
        );
        return acceptance;
      }))!;
      await _tap(tester, 'Enter peer approval');
      await _tap(tester, 'Paste from clipboard');
      await _tap(tester, 'Continue');
      await _waitFor(tester, find.text('Paired device'));
      final status = (await tester.runAsync(local.status))!;
      expect(status.approvedPairKeyIds.keys, [other.device.fingerprint]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'bundle and workspace projection require separate explicit approvals, followed by reviewed revoke',
    (tester) async {
      final setup = (await tester.runAsync(() async {
        final local = await workspace('local');
        final remote = await workspace(
          'remote',
          workspaceId: local.workspaceId,
        );
        await makePair(local, remote);
        await local.writeLocalChange(
          record: _conflictNote,
          kind: SyncChangeKind.patch,
          fields: {'title': 'Original note'},
        );
        final seed = (await local.exportFor(remote.device.fingerprint))!;
        await remote.commitIncoming(
          await remote.previewIncoming(
            bytes: seed.bytes,
            senderId: local.device.fingerprint,
          ),
        );
        await local.writeLocalChange(
          record: _conflictNote,
          kind: SyncChangeKind.patch,
          fields: {'body': 'Offline edit'},
        );
        await remote.writeLocalChange(
          record: _conflictNote,
          kind: SyncChangeKind.delete,
        );
        await remote.writeLocalChange(
          record: _newNote,
          kind: SyncChangeKind.patch,
          fields: {'title': 'New note'},
        );
        final bundle = (await remote.exportFor(
          local.device.fingerprint,
          known: (await local.status()).watermark,
        ))!;
        return (local, remote, bundle.bytes);
      }))!;
      final (local, remote, bytes) = setup;
      var picks = 0;
      final projection = _ProjectionRecorder();
      await screen(
        tester,
        ManualSyncPageHost(
          openConfigured: () async => local,
          enable: (_) async => throw StateError('Sync is already enabled.'),
          copyToken: (_) async {},
          pasteToken: () async => null,
          pickBundle: () async {
            picks++;
            return bytes;
          },
          saveBundle: (_, _) async =>
              throw StateError('Import does not export a file.'),
        ),
        projector: projection,
        width: 480,
      );
      await _tap(tester, 'Paired device');
      await _tap(tester, 'Open change bundle');
      await _waitFor(tester, find.text('Review change bundle'));
      expect(picks, 1);
      expect(projection.previews, 0);
      final save = find.ancestor(
        of: find.text('Save reviewed bundle'),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      );
      await _waitFor(tester, save);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await _tap(tester, 'Approve removals and restores');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await _tap(tester, 'Keep both versions of conflicting records');
      await _tap(tester, 'Save reviewed bundle');
      await _waitFor(tester, find.text('Saved to the sync journal'));
      expect(projection.previews, 0);
      await _tap(tester, 'Review workspace changes');
      await _waitFor(tester, find.text('Apply to workspace'));
      expect(projection.previews, 1);
      expect(projection.applied, isEmpty);
      final unavailable = find.widgetWithText(
        CheckboxListTile,
        'Conflicting note',
      );
      expect(tester.widget<CheckboxListTile>(unavailable).onChanged, isNull);
      await _tap(tester, 'New note');
      await _tap(tester, 'Review 1 change');
      expect(find.text('Apply 1 change to your workspace?'), findsOneWidget);
      expect(projection.applied, isEmpty);
      await _tap(tester, 'Apply selected changes');
      await _waitFor(tester, find.text('Revoke this device'));
      expect(projection.applied, {_newNote});
      await _tap(tester, 'Revoke this device');
      await _waitFor(tester, find.text('Revoke this device?'));
      final current = (await tester.runAsync(local.status))!;
      expect(
        current.approvedPairKeyIds.containsKey(remote.device.fingerprint),
        isTrue,
      );
      await _tap(tester, 'Cancel');
      await _tap(tester, 'Revoke this device');
      await _tap(tester, 'Revoke device');
      await _waitFor(tester, find.text('Device revoked.'));
      expect(
        (await tester.runAsync(local.status))!.approvedPairKeyIds,
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'staging checks only reviewed rows and leaves file export separate',
    (tester) async {
      final local = (await tester.runAsync(() async {
        final inviter = await workspace('stage-local');
        final responder = await workspace(
          'stage-peer',
          workspaceId: inviter.workspaceId,
        );
        await makePair(inviter, responder);
        return inviter;
      }))!;
      final projection = _OutgoingRecorder();
      var saved = 0;
      await screen(
        tester,
        ManualSyncPageHost(
          openConfigured: () async => local,
          enable: (_) => throw StateError('The device is already paired.'),
          copyToken: (_) async {},
          pasteToken: () async => null,
          pickBundle: () async => null,
          saveBundle: (_, _) async => saved++,
        ),
        projector: projection,
      );
      await _tap(tester, 'Paired device');
      await _tap(tester, 'Choose records');
      await _waitFor(tester, find.text('A saved task'));
      expect(projection.staged, isEmpty);
      final initial = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Stage records'),
      );
      expect(initial.onPressed, isNull);
      await _tap(tester, 'A saved task');
      await _tap(tester, 'Stage 1 record');
      await _waitFor(
        tester,
        find.text('1 record staged. Export when you are ready to share them.'),
      );
      expect(projection.staged, {_OutgoingRecorder.task});
      expect(saved, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'opening a shared folder bundle keeps review and workspace apply separate',
    (tester) async {
      final (local, folder, outgoing) = (await tester.runAsync(() async {
        final local = await workspace('folder-local');
        final remote = await workspace(
          'folder-remote',
          workspaceId: local.workspaceId,
        );
        await makePair(local, remote);
        await remote.writeLocalChange(
          record: _newNote,
          kind: SyncChangeKind.patch,
          fields: {'title': 'Review this note'},
        );
        final folder = await Directory.fromUri(temporary.uri.resolve('shared'))
            .create();
        final outgoing = SyncFolderExchange(
          workspace: remote,
          peerId: local.device.fingerprint,
          path: folder.path,
        );
        await outgoing.send();
        return (local, folder, outgoing);
      }))!;
      final projection = _ProjectionRecorder();
      await screen(
        tester,
        ManualSyncPageHost(
          openConfigured: () async => local,
          enable: (_) => throw StateError('The device is already paired.'),
          copyToken: (_) async {},
          pasteToken: () async => null,
          pickBundle: () => throw StateError('The folder is already selected.'),
          saveBundle: (_, _) =>
              throw StateError('The folder is already selected.'),
          pickSharedFolder: () async => folder.path,
        ),
        projector: projection,
      );
      await _tap(tester, 'Paired device');
      expect(find.text('Open from folder'), findsNothing);
      await _tap(tester, 'Choose folder');
      await _tap(tester, 'Open from folder');
      await _waitFor(tester, find.text('Review this note'));
      expect(await tester.runAsync(() => local.readRecord(_newNote)), isNull);
      expect(await tester.runAsync(() => folder.list().length), 1);
      await _tap(tester, 'Cancel');
      await _tap(tester, 'Open from folder');
      await _tap(tester, 'Save reviewed bundle');
      await _waitFor(tester, find.text('Review workspace changes'));
      expect(await tester.runAsync(() => folder.list().length), 1);
      expect(projection.previews, 0);
      await _tap(tester, 'Finish folder review');
      await _waitFor(
        tester,
        find.text('Change bundle saved in the sync journal.'),
      );
      expect(await tester.runAsync(() => folder.list().length), 2);
      expect(await tester.runAsync(outgoing.send), isNull);
      expect(projection.applied, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mailbox setup validates locally and keeps the token scoped to the screen',
    (tester) async {
      final local = (await tester.runAsync(() async {
        final inviter = await workspace('mailbox-local');
        final responder = await workspace(
          'mailbox-peer',
          workspaceId: inviter.workspaceId,
        );
        await makePair(inviter, responder);
        return inviter;
      }))!;
      await screen(
        tester,
        ManualSyncPageHost(
          openConfigured: () async => local,
          enable: (_) => throw StateError('The device is already paired.'),
          copyToken: (_) async {},
          pasteToken: () async => null,
          pickBundle: () async => null,
          saveBundle: (_, _) async {},
          allowHttpsMailbox: true,
        ),
      );
      await _tap(tester, 'Paired device');
      expect(find.text('Send to mailbox'), findsNothing);
      await _tap(tester, 'Choose mailbox');
      final address = find.widgetWithText(TextField, 'HTTPS address');
      final accessToken = find.widgetWithText(TextField, 'Access token');
      final tokenField = tester.widget<TextField>(accessToken);
      expect(tokenField.obscureText, isTrue);
      expect(tokenField.autofillHints, isNull);
      await tester.enterText(address, 'http://mailbox.example.test');
      await tester.enterText(
        accessToken,
        base64Url.encode(List.filled(32, 42)).replaceAll('=', ''),
      );
      await _tap(tester, 'Use mailbox');
      expect(
        find.text('Enter the HTTPS address of your mailbox.'),
        findsOneWidget,
      );
      await tester.enterText(address, 'https://mailbox.example.test');
      await _tap(tester, 'Use mailbox');
      await _waitFor(tester, find.text('Send to mailbox'));
      expect(find.text('Open from mailbox'), findsOneWidget);
      expect(
        find.widgetWithText(Tooltip, 'https://mailbox.example.test'),
        findsOneWidget,
      );
      expect(
        find.text('The mailbox could not complete this transfer.'),
        findsNothing,
      );
      await _tap(tester, 'Disconnect mailbox');
      expect(find.text('Send to mailbox'), findsNothing);
      expect(find.text('Choose mailbox'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await _waitFor(tester, target);
  await tester.pump(const Duration(milliseconds: 350));
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.pump(const Duration(milliseconds: 270));
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 60; attempt++) {
    await tester.pump(const Duration(milliseconds: 60));
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
  expect(finder, findsWidgets);
}

final class _MemoryVault implements SyncSecretVault {
  final _values = <String, String>{};
  @override
  Future<String?> read(String reference) async => _values[reference];
  @override
  Future<void> delete(String reference) async => _values.remove(reference);
  @override
  Future<void> write(String reference, String secret) async =>
      _values[reference] = secret;
}

final class _ProjectionRecorder implements ManualSyncProjector {
  var previews = 0;
  Set<SyncRecordKey> applied = {};

  @override
  Future<ManualSyncProjectionPreview> previewIncoming({
    required ManualSyncWorkspace sync,
    required SyncImportPreview imported,
    required SyncJournalStatus committed,
  }) async {
    previews++;
    expect(imported.hasConflicts, isTrue);
    return ManualSyncProjectionPreview(
      syncWorkspaceId: sync.workspaceId,
      syncRevision: committed.revision,
      expectedWorkspaceRevision: 4,
      records: const [
        ManualSyncProjectionRecord(
          key: _conflictNote,
          title: 'Conflicting note',
          action: ManualSyncProjectionAction.resolveConflict,
        ),
        ManualSyncProjectionRecord(
          key: _newNote,
          title: 'New note',
          action: ManualSyncProjectionAction.add,
        ),
      ],
    );
  }

  @override
  Future<WorkspaceRevision> applyIncoming(
    ManualSyncProjectionPreview preview, {
    required Set<SyncRecordKey> selected,
  }) async {
    applied = selected;
    return WorkspaceRevision(
      revision: preview.expectedWorkspaceRevision + 1,
      snapshot: WorkspaceSnapshot(
        workspaceJson: '{"events":[],"tasks":[],"notes":[]}',
        gymSessionJson: const [],
        workoutPlanJson: const [],
      ),
    );
  }
}

final class _OutgoingRecorder extends _ProjectionRecorder
    implements ManualSyncOutgoing {
  static const task = (kind: SyncRecordKind.task, id: 'task');
  Set<SyncRecordKey> staged = {};

  @override
  Future<ManualSyncOutgoingPreview> previewOutgoing({
    required ManualSyncWorkspace sync,
    String query = '',
  }) async => ManualSyncOutgoingPreview(
    syncRevision: 1,
    expectedWorkspaceRevision: 1,
    records: const [
      ManualSyncOutgoingRecord(
        key: task,
        title: 'A saved task',
        details: 'Task · Work',
      ),
      ManualSyncOutgoingRecord(
        key: _newNote,
        title: 'A saved note',
        details: 'Note · Outline',
      ),
    ],
    hasMore: false,
  );

  @override
  Future<int> stageOutgoing(
    ManualSyncOutgoingPreview preview, {
    required Set<SyncRecordKey> selected,
  }) async {
    staged = selected;
    return staged.length;
  }
}
