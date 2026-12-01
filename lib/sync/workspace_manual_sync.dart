import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../notes/note_model.dart';
import '../notes/note_trash.dart';
import '../storage/src/snapshot_codec.dart';
import '../storage/workspace_store.dart';
import '../task_model.dart';
import 'manual_sync_contracts.dart';
import 'manual_sync_workspace.dart';
import 'src/sync_wire.dart' show maxLocalSyncBatchChanges;
import 'src/workspace_sync_record.dart';

part 'src/workspace_manual_sync_projection.dart';

/// Explicit Task, Calendar event and Note selection for native manual sync.
/// Transfer review and the live workspace commit are deliberately separate.
final class WorkspaceManualSyncProjector
    implements ManualSyncProjector, ManualSyncOutgoing {
  WorkspaceManualSyncProjector({
    required this._store,
    Future<void> Function()? flushWorkspaceWrites,
    this._onRestored,
  }) : _flush = flushWorkspaceWrites;

  final WorkspaceStore _store;
  final Future<void> Function()? _flush;
  final Future<void> Function(WorkspaceRevision)? _onRestored;
  final _incoming = Expando<_IncomingPlan>();
  final _outgoing = Expando<_OutgoingPlan>();

  Future<WorkspaceRevision> _read() async {
    await _flush?.call();
    return _store.read();
  }

  @override
  Future<ManualSyncProjectionPreview> previewIncoming({
    required ManualSyncWorkspace sync,
    required SyncImportPreview imported,
    required SyncJournalStatus committed,
  }) async {
    sync.verifyCommittedImport(imported, committed);
    await _verifyJournal(sync, committed.revision);
    final saved = await _read();
    final owner = (
      workspace: committed.workspaceId.value,
      device: committed.localDeviceId,
    );
    final rows = await compute(_reviewIncoming, (
      saved.snapshot,
      imported.records,
      owner,
    ));
    await _verifyJournal(sync, committed.revision);
    final preview = ManualSyncProjectionPreview(
      syncWorkspaceId: committed.workspaceId,
      syncRevision: committed.revision,
      expectedWorkspaceRevision: saved.revision,
      records: rows.map((row) => row.review),
    );
    _incoming[preview] = (
      session: sync,
      owner: owner,
      reviewedAt: DateTime.now().toUtc(),
      base: saved,
      operations: {
        for (final row in rows)
          if (row.review.selectable) row.review.key: row,
      },
    );
    return preview;
  }

  @override
  Future<WorkspaceRevision> applyIncoming(
    ManualSyncProjectionPreview preview, {
    required Set<SyncRecordKey> selected,
  }) async {
    final plan = _incoming[preview];
    if (plan == null ||
        selected.isEmpty ||
        !selected.every(plan.operations.containsKey)) {
      throw const SyncJournalException('Review the records to apply first.');
    }
    await plan.session.verifyActiveInstallation();
    final keys = selected.toList()..sort(_recordOrder);
    final expected = plan.base.revision;
    final current = await _read();
    final operationId =
        'sync-projection-${digestText(jsonEncode([
          preview.syncWorkspaceId.value,
          preview.syncRevision,
          expected,
          for (final key in keys) [key.kind.name, key.id],
        ]))}';
    final backup = await compute(_projectRecords, (
      plan.base,
      [for (final key in keys) plan.operations[key]!],
      plan.owner,
      plan.reviewedAt,
    ));
    Future<WorkspaceRevision> publish() => _store.restoreBackup(
      backup,
      expectedRevision: expected,
      operationId: operationId,
    );
    // The store recognizes an already published operation before its CAS.
    // That allows a retry after interruption to load the latest workspace.
    final result = await plan.session.applyAtRevision(
      current.revision > expected ? null : preview.syncRevision,
      publish,
    );
    await _onRestored?.call(result);
    return result;
  }

  @override
  Future<ManualSyncOutgoingPreview> previewOutgoing({
    required ManualSyncWorkspace sync,
    String query = '',
  }) async {
    final saved = await _read();
    final journal = await sync.status();
    final result = await compute(_reviewOutgoing, (
      saved.snapshot,
      query,
      (workspace: journal.workspaceId.value, device: journal.localDeviceId),
    ));
    final candidates = {
      for (final record in result.records)
        record.key: (record: record, kind: SyncChangeKind.patch),
    };
    var hasMore = result.hasMore;
    for (final record in result.deletions) {
      final current = await sync.readRecord(record.key);
      if (current == null || current.state == SyncRecordState.deleted) continue;
      if (candidates.length == _maximumOutgoingReviewRows) {
        hasMore = true;
        break;
      }
      candidates[record.key] = (record: record, kind: SyncChangeKind.delete);
    }
    await _verifyJournal(sync, journal.revision);
    final preview = ManualSyncOutgoingPreview(
      syncRevision: journal.revision,
      expectedWorkspaceRevision: saved.revision,
      records: [
        for (final candidate in candidates.values)
          ManualSyncOutgoingRecord(
            key: candidate.record.key,
            title: candidate.record.title,
            details: candidate.kind == SyncChangeKind.delete
                ? 'Remove from paired workspaces · Recently Deleted'
                : candidate.record.details,
          ),
      ],
      hasMore: hasMore,
    );
    _outgoing[preview] = (
      session: sync,
      records: candidates,
      bases: result.bases,
    );
    return preview;
  }

  @override
  Future<int> stageOutgoing(
    ManualSyncOutgoingPreview preview, {
    required Set<SyncRecordKey> selected,
  }) async {
    final plan = _outgoing[preview];
    if (plan == null ||
        selected.isEmpty ||
        selected.length > maxLocalSyncBatchChanges ||
        !selected.every(plan.records.containsKey)) {
      throw const SyncJournalException('Review the records to stage first.');
    }
    Future<void> verifyWorkspace() async {
      verifyRevision(
        preview.expectedWorkspaceRevision,
        (await _read()).revision,
      );
    }

    await verifyWorkspace();
    await _verifyJournal(plan.session, preview.syncRevision);
    final updates = <ManualSyncLocalRecord>[];
    final keys = selected.toList()..sort(_recordOrder);
    for (final key in keys) {
      final current = await plan.session.readRecord(key);
      final candidate = plan.records[key]!;
      final record = candidate.record;
      if (candidate.kind == SyncChangeKind.delete) {
        final previous = current == null ? null : _readJournalRecord(current);
        if (current == null || current.state == SyncRecordState.deleted) {
          continue;
        }
        if (current.hasConflicts || previous?.canonical != record.canonical) {
          throw const SyncJournalException(
            'A paired device changed this note. Review its newer version before staging removal.',
          );
        }
        updates.add((key: key, kind: SyncChangeKind.delete, fields: const {}));
        continue;
      }
      if (current != null) {
        final previous = _readJournalRecord(current);
        if (current.state != SyncRecordState.active ||
            current.hasConflicts ||
            previous == null) {
          if (key.kind == SyncRecordKind.note &&
              (current.state != SyncRecordState.active ||
                  current.hasConflicts)) {
            throw const SyncJournalException(
              'This note has unresolved changes in the sync journal. Duplicate the saved note in Notes to share a copy.',
            );
          }
          throw const SyncJournalException(
            'One of these records has unresolved changes in the sync journal.',
          );
        }
        if (previous.canonical == record.canonical) continue;
        if (!_authoredHere(current, plan.session.device.fingerprint) &&
            plan.bases[_baseKey(key)] != digestText(previous.canonical)) {
          throw const SyncJournalException(
            'Review the newer paired version before staging this device’s changes.',
          );
        }
      }
      updates.add((
        key: key,
        kind: SyncChangeKind.patch,
        fields: record.journalFields,
      ));
    }
    if (updates.isEmpty) {
      await verifyWorkspace();
      await _verifyJournal(plan.session, preview.syncRevision);
      return 0;
    }
    await plan.session.writeLocalRecords(
      records: updates,
      expectedRevision: preview.syncRevision,
      verifyWorkspace: verifyWorkspace,
    );
    return updates.length;
  }
}

typedef _IncomingPlan = ({
  ManualSyncWorkspace session,
  _ProjectionOwner owner,
  DateTime reviewedAt,
  WorkspaceRevision base,
  Map<SyncRecordKey, _ProjectionRow> operations,
});
typedef _OutgoingPlan = ({
  ManualSyncWorkspace session,
  Map<SyncRecordKey, ({WorkspaceSyncRecord record, SyncChangeKind kind})>
  records,
  Map<String, String> bases,
});

Future<void> _verifyJournal(ManualSyncWorkspace sync, int expected) async {
  final actual = (await sync.status()).revision;
  if (actual != expected) throw SyncJournalRevisionConflict(expected, actual);
}

int _recordOrder(SyncRecordKey a, SyncRecordKey b) {
  final byKind = a.kind.index.compareTo(b.kind.index);
  return byKind == 0 ? a.id.compareTo(b.id) : byKind;
}
