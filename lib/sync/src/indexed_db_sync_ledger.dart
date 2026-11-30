import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../storage/src/indexed_db_records.dart';
import '../../storage/workspace_store.dart';
import 'browser_sync_storage.dart';
import 'sync_journal_storage.dart';
import 'sync_journal_types.dart';

const _headLength = 8 + syncLedgerHeadBytes;
const _missingHead = SyncJournalException('The sync journal head is missing.');
const _invalidLedger = SyncJournalException(
  'The browser sync journal failed its integrity checks.',
);

final class IndexedDbSyncLedger implements SyncLedger {
  IndexedDbSyncLedger(this._database, this._prefix, this._lock);

  final IndexedDbRecords _database;
  final String _prefix;
  final String _lock;
  ({Completer<void> release, Future<void> finished})? _held;

  String get _head => '$_prefix/head';
  String _entry(int revision) => '$_prefix/entry/$revision';

  @override
  Future<SyncLedgerHead?> readHead() =>
      _database.transact<SyncLedgerHead?>((transaction) {
        transaction.getBytes(_head, (bytes) {
          transaction.finish(bytes == null ? null : _decodeHead(bytes));
        });
      });

  @override
  Future<void> initialize(SyncLedgerHead head) => _write(() {
    return _database.transact<void>((transaction) {
      transaction.getBytes(_head, (existing) {
        if (existing != null) {
          transaction.finish(null);
          return;
        }
        transaction.getBytes(_entry(1), (entry) {
          if (entry != null) throw _missingHead;
          transaction.putBytes(_head, _encodeHead(head));
          transaction.finish(null);
        });
      });
    }, write: true);
  });

  @override
  Future<List<SyncLedgerEntry>> readPage({
    required int after,
    required int through,
  }) => _database.transact<List<SyncLedgerEntry>>((transaction) {
    final end = math.min(after + 8, through);
    final rows = <SyncLedgerEntry>[];
    void read(int revision) {
      if (revision > end) {
        transaction.finish(rows);
        return;
      }
      transaction.getBytes(_entry(revision), (bytes) {
        if (bytes == null ||
            bytes.length < 29 ||
            bytes.length > syncLedgerMaximumEntryBytes) {
          throw _invalidLedger;
        }
        rows.add((revision: revision, encrypted: bytes));
        read(revision + 1);
      });
    }

    read(after + 1);
  });

  @override
  Future<void> append({
    required int expectedRevision,
    required SyncLedgerHead head,
    required Uint8List encrypted,
  }) => _write(() {
    return _database.transact<void>((transaction) {
      transaction.getBytes(_head, (bytes) {
        final current = _verifyHead(bytes, expectedRevision);
        if (head.revision != expectedRevision + 1 ||
            head.bytes != current.bytes + encrypted.length) {
          throw _invalidLedger;
        }
        transaction.getBytes(_entry(head.revision), (existing) {
          if (existing != null) throw _invalidLedger;
          transaction.putBytes(_entry(head.revision), encrypted);
          transaction.putBytes(_head, _encodeHead(head));
          transaction.finish(null);
        });
      });
    }, write: true);
  });

  @override
  Future<void> holdRevision(int expectedRevision) async {
    if (_held != null) throw _invalidLedger;
    final entered = Completer<void>();
    final release = Completer<void>();
    final finished = _write(() async {
      await _database.transact<void>((transaction) {
        transaction.getBytes(_head, (bytes) {
          _verifyHead(bytes, expectedRevision);
          transaction.finish(null);
        });
      });
      entered.complete();
      await release.future;
    });
    _held = (release: release, finished: finished);
    unawaited(
      finished.then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          if (!entered.isCompleted) entered.completeError(error, stack);
        },
      ),
    );
    try {
      await entered.future;
    } catch (_) {
      _held = null;
      rethrow;
    }
  }

  @override
  Future<void> releaseRevision() async {
    final held = _held;
    if (held == null) return;
    _held = null;
    held.release.complete();
    await held.finished;
  }

  Future<T> _write<T>(Future<T> Function() operation) async {
    try {
      return await withBrowserSyncLock(_lock, operation);
    } on BrowserSyncStorageException catch (error) {
      throw SyncJournalException(error.message);
    } on WorkspaceStoreException catch (error) {
      throw SyncJournalException(error.message);
    }
  }

  @override
  Future<void> close() async {
    try {
      await releaseRevision();
    } finally {
      await _database.close();
    }
  }
}

SyncLedgerHead _verifyHead(Uint8List? bytes, int expectedRevision) {
  if (bytes == null) throw _missingHead;
  final head = _decodeHead(bytes);
  if (head.revision != expectedRevision) {
    throw SyncJournalRevisionConflict(expectedRevision, head.revision);
  }
  return head;
}

SyncLedgerHead _decodeHead(Uint8List bytes) {
  if (bytes.length != _headLength) throw _invalidLedger;
  final data = ByteData.sublistView(bytes);
  final revision = data.getUint32(0);
  final capacity = data.getUint32(4);
  if (revision > syncLedgerMaximumRows || capacity > syncLedgerMaximumBytes) {
    throw _invalidLedger;
  }
  return (
    revision: revision,
    bytes: capacity,
    auth: Uint8List.sublistView(bytes, 8),
  );
}

Uint8List _encodeHead(SyncLedgerHead head) {
  final bytes = Uint8List(_headLength)..setRange(8, _headLength, head.auth);
  ByteData.sublistView(bytes)
    ..setUint32(0, head.revision)
    ..setUint32(4, head.bytes);
  return bytes;
}
