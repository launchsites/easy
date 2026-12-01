import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:easy/storage/src/indexed_db_workspace_store.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/sync/manual_sync_contracts.dart';
import 'package:easy/sync/manual_sync_installation.dart';
import 'package:easy/sync/manual_sync_workspace.dart';
import 'package:easy/sync/src/paired_sync_transport.dart';
import 'package:easy/sync/src/sync_mailbox_web.dart';
import 'package:easy/sync/sync_mailbox_exchange.dart';
import 'package:easy/sync/workspace_manual_sync.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

@JS('easyMailboxFixture')
external _Options get _options;

@JS('easyMailboxFixtureResult')
external set _result(JSAny? value);

@JS('easyReplacementReady')
external set _replacementReady(JSBoolean value);

@JS('easyReplacementGate')
external JSPromise<JSAny?> get _replacementGate;

extension type _Options._(JSObject _) implements JSObject {
  external String get endpoint;
  external String get senderToken;
  external String get recipientToken;
  external bool get deniedOrigin;
  external String get workflow;
  external String get workspaceId;
  external String get fingerprint;
}

const _note = (kind: SyncRecordKind.note, id: 'tls-source-note');
const _baseTitle = 'A synthetic source note';
const _baseText = 'A first note for the browser relay test';
const _editedText = 'An edit queued while the receipt was missing';
const _privateTitle = 'A note that stays in the recipient workspace';
const _password = 'disposable test vault meadow atlas';
const _incomingBundle = (kind: SyncExchangePacketKind.bundle, incoming: true);
const _outgoingProgress = (
  kind: SyncExchangePacketKind.progress,
  incoming: false,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final result = switch (_options.workflow) {
      'seed' => await _seedReplacementFixture(),
      'replace' => await _replaceFixture(),
      'restart' => await _checkReplacementFixture(),
      _ =>
        _options.deniedOrigin
            ? await _verifyDeniedOrigin()
            : await _verifyExchange(),
    };
    _result = result.jsify();
  } catch (error, stack) {
    _result = {'failure': '$error', 'stack': '$stack'}.jsify();
  }
}

Future<Map<String, Object>> _seedReplacementFixture() async {
  final installation = _installation('replacement');
  final store = await _targetStore('replacement');
  try {
    await store.read();
    final workspace = await installation.enable(null);
    await workspace.writeLocalChange(
      record: _note,
      kind: SyncChangeKind.patch,
      fields: {'title': _baseTitle},
    );
    return {
      'workspaceId': workspace.workspaceId.value,
      'fingerprint': workspace.device.fingerprint,
    };
  } finally {
    await installation.close();
    await store.close();
  }
}

Future<Map<String, Object>> _replaceFixture() async {
  final installation = _installation(
    'replacement',
    beforeReplacement: () async {
      _replacementReady = true.toJS;
      await _replacementGate.toDart;
    },
  );
  try {
    final original = (await installation.openConfigured())!;
    final reviewed = await installation.reviewReplacement();
    try {
      final updated = await installation.replace(reviewed);
      _require(
        updated.workspaceId != original.workspaceId &&
            updated.device.fingerprint != _options.fingerprint &&
            (await updated.status()).changes == 0,
        'Replacement authored old history.',
      );
      return {
        'active': true,
        'workspaceId': updated.workspaceId.value,
        'fingerprint': updated.device.fingerprint,
      };
    } on SyncVaultException catch (error) {
      _require(
        error.message.contains('sync installation changed'),
        'The contender failed before checking the shared activation pointer.',
      );
      try {
        await original.writeLocalChange(
          record: _note,
          kind: SyncChangeKind.patch,
          fields: {'title': 'Stale signature'},
        );
      } on SyncVaultException catch (stale) {
        _require(
          stale.message.contains('sync installation changed'),
          'The contender did not lose old signing authority.',
        );
        return {'active': false, 'staleSigningDenied': true};
      }
      throw StateError('The stale tab signed after replacement.');
    }
  } finally {
    await installation.close();
  }
}

Future<Map<String, Object>> _checkReplacementFixture() async {
  final installation = _installation('replacement');
  final store = await _targetStore('replacement');
  final vault = await openSyncPasswordVault(
    passphrase: _password,
    filePath: 'https-fixture.replacement',
    createIfMissing: false,
  );
  final archive = await ManualSyncWorkspace.open(
    credentials: SyncDeviceCredentials(vault),
    workspaceId: SyncWorkspaceId(_options.workspaceId),
    databasePath: 'https-fixture.replacement',
  );
  try {
    final active = (await installation.openConfigured())!;
    _require(
      active.workspaceId != archive.workspaceId &&
          (await active.status()).changes == 0 &&
          archive.device.fingerprint == _options.fingerprint &&
          (await archive.readRecord(_note))?.fields['title']?.single.value ==
              _baseTitle &&
          (await store.read()).snapshot.workspaceJson.contains(_privateTitle),
      'The prior identity, journal or local workspace did not survive.',
    );
    return {
      'restartKeptPreviousJournalAndWorkspace': true,
      'fingerprint': active.device.fingerprint,
    };
  } finally {
    await archive.close();
    await vault.close();
    await installation.close();
    await store.close();
  }
}

SyncMailboxConfiguration _configuration(String token, {String path = ''}) =>
    SyncMailboxConfiguration(
      address: '${_options.endpoint}$path',
      token: token,
    );

Future<Map<String, Object>> _verifyDeniedOrigin() async {
  final store = await _targetStore('denied');
  try {
    final before = await store.read();
    final transport = openSyncMailbox(_configuration(_options.recipientToken));
    await _fails(
      () => transport.read(_incomingBundle),
      'allowed browser origins',
    );
    final after = await store.read();
    _require(
      after.revision == before.revision &&
          after.snapshot.workspaceJson == before.snapshot.workspaceJson,
      'Denied browser origin changed the workspace.',
    );
    return {'deniedOriginPreservedWorkspace': true};
  } finally {
    await store.close();
  }
}

Future<Map<String, Object>> _verifyExchange() async {
  final sourceInstall = _installation('source');
  var destinationInstall = _installation('recipient');
  final sourceStore = await openIndexedDbWorkspaceStore(
    databaseName: 'easy.mailbox.browser.fixture.source',
    readLegacy: () async => _snapshot([_row(_note.id, _baseTitle, _baseText)]),
  );
  final destinationStore = await _targetStore('recipient');
  try {
    final source = await sourceInstall.enable(null);
    var destination = await destinationInstall.enable(source.workspaceId);
    await _pair(source, destination);
    final author = WorkspaceManualSyncProjector(store: sourceStore);
    final target = WorkspaceManualSyncProjector(store: destinationStore);
    Future<void> stage() async {
      final review = await author.previewOutgoing(sync: source);
      final changed = await author.stageOutgoing(review, selected: {_note});
      _require(changed == 1, 'The source edit was not staged.');
    }

    SyncMailboxExchange receiver() => SyncMailboxExchange(
      workspace: destination,
      peerId: source.device.fingerprint,
      configuration: _configuration(_options.recipientToken),
    );

    final sender = SyncMailboxExchange(
      workspace: source,
      peerId: destination.device.fingerprint,
      configuration: _configuration(_options.senderToken),
    );
    await stage();
    // The relay commits the first PUT but closes its TLS response.
    final original = await sender.send();
    _require(
      original != null && !original.retryOfPending,
      'Upload did not reconcile.',
    );

    final edited = _snapshot([_row(_note.id, _baseTitle, _editedText)]);
    await sourceStore.save(WorkspaceMutation.workspace(edited.workspaceJson));
    await stage();
    final waiting = await sender.send();
    _require(
      waiting != null &&
          waiting.retryOfPending &&
          base64Encode(waiting.bytes) == base64Encode(original!.bytes),
      'A pending page changed before its receipt.',
    );

    final incoming = (await receiver().reviewIncoming())!;
    final saved = await destination.commitIncoming(incoming);
    final baseline = await destinationStore.read();
    final wrongToken = base64Url
        .encode(List<int>.filled(32, 42))
        .split('=')
        .first;
    final wrong = openSyncMailbox(_configuration(wrongToken));
    await _fails(
      () => wrong.read(_incomingBundle),
      'did not accept this access token',
    );
    await _fails(
      () => wrong.publish(
        _outgoingProgress,
        Uint8List.fromList([1]),
        priorVersion: null,
      ),
      'did not accept this access token',
    );
    await _fails(
      () => receiver().acknowledge(incoming, saved),
      'did not accept this access token',
    );
    await _fails(
      () => receiver().acknowledge(incoming, saved),
      'allowed browser origins',
    );
    final untouched = await destinationStore.read();
    _require(
      untouched.revision == baseline.revision &&
          untouched.snapshot.workspaceJson == baseline.snapshot.workspaceJson,
      'A denied or interrupted receipt changed the live workspace.',
    );

    await destinationInstall.close();
    destinationInstall = _installation('recipient');
    destination = (await destinationInstall.openConfigured())!;
    final replay = (await receiver().reviewIncoming())!;
    _require(
      replay.changeCount == 0 && replay.duplicateCount == 1,
      'Replay was not idempotent.',
    );
    final again = await destination.commitIncoming(replay);
    _require(again.revision == saved.revision, 'Replay advanced the journal.');
    final apply = await target.previewIncoming(
      sync: destination,
      imported: replay,
      committed: again,
    );
    _require(
      apply.records.single.action == ManualSyncProjectionAction.add,
      'Missing workspace review.',
    );
    await target.applyIncoming(apply, selected: {_note});
    await receiver().acknowledge(replay, again);
    await destinationInstall.close();
    destinationInstall = _installation('recipient');
    destination = (await destinationInstall.openConfigured())!;

    final next = (await sender.send())!;
    _require(
      !next.retryOfPending,
      'The authenticated receipt did not advance the page.',
    );
    final changed = (await receiver().reviewIncoming())!;
    final committed = await destination.commitIncoming(changed);
    final update = await target.previewIncoming(
      sync: destination,
      imported: changed,
      committed: committed,
    );
    final finalWorkspace = await target.applyIncoming(
      update,
      selected: {_note},
    );
    await receiver().acknowledge(changed, committed);
    _require(await sender.send() == null, 'Both journals did not converge.');
    _require(
      finalWorkspace.snapshot.workspaceJson.contains(_editedText) &&
          finalWorkspace.snapshot.workspaceJson.contains(_privateTitle),
      'The reviewed selection lost the edit or an unrelated local note.',
    );

    PairedSyncTransport endpoint(String path) => openSyncMailbox(
      _configuration(_options.recipientToken, path: path),
      timeout: const Duration(seconds: 3),
    );
    await _fails(
      () => endpoint('/hidden-etag').read(_incomingBundle),
      'missing a readable ETag',
    );
    await _fails(
      () => endpoint('/oversize').read(_outgoingProgress),
      'invalid transfer response',
    );
    await _fails(
      () => endpoint('/redirect').read(_incomingBundle),
      'allowed browser origins',
    );
    return {
      'lostPublicationReconciled': true,
      'wrongTokenPreservedWorkspace': true,
      'forbiddenReceiptPreservedWorkspace': true,
      'interruptedReceiptPreservedWorkspace': true,
      'committedReceiptSurvivedLostResponseAndRestart': true,
      'replayKeptJournalRevision': true,
      'reviewedWorkspaceConverged': true,
      'rejectedHiddenEtagOversizeAndRedirect': true,
    };
  } finally {
    await Future.wait([
      sourceStore.close(),
      destinationStore.close(),
      sourceInstall.close(),
      destinationInstall.close(),
    ]);
  }
}

Future<void> _fails(Future<void> Function() operation, String message) async {
  try {
    await operation();
  } on SyncJournalException catch (error) {
    _require(
      error.message.contains(message),
      'Unexpected mailbox failure: $error',
    );
    return;
  }
  throw StateError('Expected mailbox failure: $message');
}

void _require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

ManualSyncInstallation _installation(
  String profile, {
  Future<void> Function()? beforeReplacement,
}) => ManualSyncInstallation.withPassphrase(
  preferences: SharedPreferencesAsync(),
  databasePath: 'https-fixture.$profile',
  unlock: (setup, {filePath}) async {
    if (setup && filePath != null) await beforeReplacement?.call();
    return openSyncPasswordVault(
      passphrase: _password,
      filePath: filePath ?? 'https-fixture.$profile',
      createIfMissing: setup,
    );
  },
);

Future<WorkspaceHistoryStore> _targetStore(String profile) =>
    openIndexedDbWorkspaceStore(
      databaseName: 'easy.mailbox.browser.fixture.$profile',
      readLegacy: () async =>
          _snapshot([_row('private-target', _privateTitle, '')]),
    );

Map<String, Object> _row(String id, String title, String body) => {
  'id': id,
  'title': title,
  'body': body,
  'updated': '2026-11-30T06:00:00.000Z',
};

WorkspaceSnapshot _snapshot(List<Map<String, Object>> notes) =>
    WorkspaceSnapshot(
      workspaceJson: jsonEncode({'tasks': [], 'events': [], 'notes': notes}),
      gymSessionJson: const [],
      workoutPlanJson: const [],
    );

Future<void> _pair(
  ManualSyncWorkspace source,
  ManualSyncWorkspace target,
) async {
  final invitation = await source.createInvitation();
  final response = await target.respond(invitation.code);
  final review = await invitation.receiveResponse(response.code);
  final leftApproval = await review.confirmComparison(
    response.review.comparisonCode,
  );
  final rightApproval = await response.review.confirmComparison(
    review.comparisonCode,
  );
  final left = await review.finish(rightApproval);
  final right = await response.review.finish(leftApproval);
  try {
    await source.approvePair(left, expectedRevision: 0);
    await target.approvePair(right, expectedRevision: 0);
  } finally {
    left.discard();
    right.discard();
  }
}
