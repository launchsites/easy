import 'dart:typed_data';

import '../../storage/src/indexed_db_records.dart';
import 'browser_sync_storage.dart';
import 'indexed_db_sync_ledger.dart';
import 'sync_change.dart';
import 'sync_journal_core.dart';
import 'sync_journal_types.dart';
import 'sync_replica.dart';
import 'sync_security.dart';

Future<SyncJournal?> openPlatformSyncJournal({
  required SyncWorkspaceId workspaceId,
  required SyncDevicePublicKey localDevicePublicKey,
  required SyncJournalKey journalKey,
  String? databasePath,
  required bool createIfMissing,
}) async {
  final name = browserSyncDatabase(databasePath);
  final workspace = 'journal/${workspaceId.value}';
  try {
    final ledger = IndexedDbSyncLedger(
      await openIndexedDbRecords(name),
      workspace,
      '$name/$workspace',
    );
    final core = await SyncJournalCore.open(
      ledger: ledger,
      workspaceId: workspaceId,
      local: localDevicePublicKey,
      keyBytes: journalKey.copyBytesForSecureStorage(),
      createIfMissing: createIfMissing,
    );
    return _BrowserSyncJournal(core);
  } on SyncJournalException {
    rethrow;
  } catch (_) {
    throw const SyncJournalException(
      'The browser sync journal could not be opened.',
    );
  }
}

/// Serializes each tab's in-memory replica as the native worker does. The
/// IndexedDB ledger and Web Locks still arbitrate among tabs and processes.
final class _BrowserSyncJournal implements SyncJournal {
  _BrowserSyncJournal(this._core);

  final SyncJournalCore _core;
  Future<void> _pending = Future.value();
  Future<void>? _closing;

  Future<T> _run<T>(Future<T> Function() operation) {
    if (_closing != null) {
      return Future.error(
        const SyncJournalException('The sync journal is closed.'),
      );
    }
    final next = _pending.then((_) => operation());
    _pending = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  @override
  Future<SyncJournalStatus> status() => _run(_core.status);

  @override
  Future<SyncRecord?> readRecord(SyncRecordKey key) =>
      _run(() => _core.readRecord(key));

  @override
  Future<SyncJournalStatus> approveDevice(
    SyncDevicePublicKey device, {
    required int expectedRevision,
    String? pairKeyId,
  }) => _run(
    () => _core.approveDevice(
      device,
      expectedRevision: expectedRevision,
      pairKeyId: pairKeyId,
    ),
  );

  @override
  Future<SyncJournalStatus> revokeDevice(
    String deviceId, {
    required int expectedRevision,
  }) => _run(
    () => _core.revokeDevice(deviceId, expectedRevision: expectedRevision),
  );

  @override
  Future<SyncJournalDraft> draftChange({
    required SyncRecordKey record,
    required SyncChangeKind kind,
    Map<String, Object?> fields = const {},
  }) =>
      _run(() => _core.draftChange(record: record, kind: kind, fields: fields));

  @override
  Future<SyncJournalStatus> commitLocal(
    SignedSyncChange change, {
    required int expectedRevision,
  }) =>
      _run(() => _core.commitLocal(change, expectedRevision: expectedRevision));

  @override
  Future<SyncJournalStatus> commitLocalBatch(
    List<SignedSyncChange> changes, {
    required int expectedRevision,
  }) => _run(
    () => _core.commitLocalBatch(changes, expectedRevision: expectedRevision),
  );

  @override
  Future<String> holdRevision(int expectedRevision) =>
      _run(() => _core.holdRevision(expectedRevision));

  @override
  Future<void> releaseRevision(String lease) =>
      _run(() => _core.releaseRevision(lease));

  @override
  Future<SyncJournalExport?> exportChanges({
    required String recipientId,
    required SyncPairKey pairKey,
    SyncVersionVector known = const SyncVersionVector.empty(),
    Uint8List? pending,
  }) => _run(
    () => _core.exportChanges(
      recipientId: recipientId,
      pairKey: pairKey,
      known: known,
      pending: pending,
    ),
  );

  @override
  Future<SyncImportPreview> previewImport({
    required Uint8List envelope,
    required String senderId,
    required SyncPairKey pairKey,
  }) => _run(
    () => _core.previewImport(
      envelope: envelope,
      senderId: senderId,
      pairKey: pairKey,
    ),
  );

  @override
  Future<SyncJournalStatus> commitImport(
    SyncImportPreview preview, {
    bool approveDestructiveChanges = false,
    bool approveConflicts = false,
  }) => _run(
    () => _core.commitImport(
      preview,
      approveDestructiveChanges: approveDestructiveChanges,
      approveConflicts: approveConflicts,
    ),
  );

  @override
  Future<void> close() => _closing ??= _pending.then((_) => _core.close());
}
