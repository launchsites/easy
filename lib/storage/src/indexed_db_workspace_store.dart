import 'dart:convert';
import 'dart:typed_data';

import 'contracts.dart';
import 'history_selection.dart';
import 'indexed_db_records.dart';
import 'snapshot_codec.dart';

const _headKey = 'head';
const _recoveryKey = 'recovery';
const _automaticLimit = 16;
const _namedLimit = 16;
const _automaticBytes = 48 * 1024 * 1024;
const _namedBytes = 96 * 1024 * 1024;
final _invalidCheckpointName = RegExp(r'[\x00-\x1f\x7f]');

typedef PreferenceWorkspaceMigration = ({
  WorkspaceRevision current,
  Map<String, String> operationIds,
  String? recovery,
});

Future<WorkspaceHistoryStore> openIndexedDbWorkspaceStore({
  required Future<WorkspaceSnapshot> Function() readLegacy,
  Future<PreferenceWorkspaceMigration?> Function()? readPreferences,
  String databaseName = 'easy.workspace.v3',
}) async {
  final database = await openIndexedDbRecords(databaseName);
  final store = _IndexedDbWorkspaceStore(database);
  try {
    await store._initialize(readLegacy, readPreferences);
    return store;
  } catch (_) {
    await database.close();
    rethrow;
  }
}

class _IndexedDbWorkspaceStore implements WorkspaceHistoryStore {
  const _IndexedDbWorkspaceStore(this._database);

  final IndexedDbRecords _database;

  Future<void> _initialize(
    Future<WorkspaceSnapshot> Function() readLegacy,
    Future<PreferenceWorkspaceMigration?> Function()? readPreferences,
  ) async {
    final exists = await _database.transact<bool>(
      (transaction) =>
          transaction.get(_headKey, (raw) => transaction.finish(raw != null)),
    );
    if (exists) return;
    final imported = await readPreferences?.call();
    final seed =
        imported?.current ??
        WorkspaceRevision(revision: 1, snapshot: await readLegacy());
    validateSnapshot(seed.snapshot);
    final encoded = _encodeVersion(seed.snapshot);

    await _database.transact<void>((transaction) {
      transaction.get(_headKey, (head) {
        // Another tab may have migrated or written while preferences were read.
        if (head == null) {
          final first = _newPoint(
            seed.revision,
            encoded,
            imported == null ? 'initial' : 'migration',
          );
          transaction.put(_versionKey(seed.revision), encoded);
          transaction.put(_headKey, _encodeHead([first]));
          if (imported != null) {
            for (final entry in imported.operationIds.entries) {
              transaction.put(_operationKey(entry.key), entry.value);
            }
            if (imported.recovery case final recovery?) {
              transaction.put(_recoveryKey, recovery);
            }
          }
        }
        transaction.finish(null);
      });
    }, write: true);
  }

  @override
  Future<WorkspaceRevision> read() => _database.transact((transaction) {
    _head(transaction, (versions) {
      _version(transaction, versions.first, transaction.finish);
    });
  });

  @override
  Future<WorkspaceRevision> save(
    WorkspaceMutation mutation, {
    int? expectedRevision,
    String? operationId,
  }) => _commit(
    mutate: mutation.apply,
    expectedRevision: expectedRevision,
    operationId: validateOperationId(operationId),
    fingerprint: operationId == null ? null : mutationFingerprint(mutation),
    kind: 'save',
  );

  @override
  Future<WorkspaceRevision> restoreBackup(
    WorkspaceBackupPreview preview, {
    required int expectedRevision,
    String? operationId,
  }) => _commit(
    mutate: (_) => preview.snapshot,
    expectedRevision: expectedRevision,
    operationId: validateOperationId(operationId),
    fingerprint: operationId == null
        ? null
        : restoreFingerprint(preview.snapshot),
    kind: 'restore',
  );

  Future<WorkspaceRevision> _commit({
    required WorkspaceSnapshot Function(WorkspaceSnapshot) mutate,
    required int? expectedRevision,
    required String? operationId,
    required String? fingerprint,
    required String kind,
  }) => _database.transact((transaction) {
    _head(transaction, (versions) {
      _version(transaction, versions.first, (current) {
        void apply(String? previous) {
          if (previous != null) {
            if (previous != fingerprint) {
              throw const WorkspaceStoreException(
                'That operation ID already belongs to a different change.',
              );
            }
            transaction.finish(current);
            return;
          }

          verifyRevision(expectedRevision, current.revision);
          final updated = mutate(current.snapshot);
          final changed = !snapshotsEqual(updated, current.snapshot);
          var next = current;
          if (changed) {
            validateSnapshot(updated);
            next = WorkspaceRevision(
              revision: current.revision + 1,
              snapshot: updated,
            );
            final encoded = _encodeVersion(updated);
            final point = _newPoint(next.revision, encoded, kind);
            transaction.put(_versionKey(next.revision), encoded);
            _retainHistory(transaction, [point, ...versions]);
            if (kind == 'restore') {
              transaction.put(_recoveryKey, utf8.decode(encodeBackup(current)));
            }
          }
          if (operationId != null) {
            transaction.put(_operationKey(operationId), fingerprint!);
          }
          transaction.finish(next);
        }

        if (operationId == null) {
          apply(null);
        } else {
          transaction.get(_operationKey(operationId), apply);
        }
      });
    });
  }, write: true);

  @override
  Future<Uint8List> createBackup() async => encodeBackup(await read());

  @override
  Future<WorkspaceBackupPreview> previewBackup(Uint8List data) async =>
      decodeBackup(data);

  @override
  Future<Uint8List?> readRecoveryBackup() => _database.transact((transaction) {
    transaction.get(_recoveryKey, (raw) {
      final bytes = raw == null ? null : Uint8List.fromList(utf8.encode(raw));
      if (bytes != null) decodeBackup(bytes);
      transaction.finish(bytes);
    });
  });

  @override
  Future<List<WorkspaceHistoryPoint>> listHistory() =>
      _database.transact((transaction) {
        _head(transaction, (versions) {
          transaction.finish(
            List.unmodifiable(versions.map((entry) => entry.point)),
          );
        });
      });

  @override
  Future<WorkspaceHistoryPoint> nameHistoryPoint(
    String name, {
    required int expectedRevision,
  }) => _database.transact((transaction) {
    _head(transaction, (versions) {
      final current = versions.first;
      verifyRevision(expectedRevision, current.point.revision);
      final label = name.trim();
      if (label.isEmpty ||
          label.length > 80 ||
          _invalidCheckpointName.hasMatch(label)) {
        throw const WorkspaceStoreException(
          'Use a checkpoint name of 1 to 80 characters.',
        );
      }
      final named = versions
          .skip(1)
          .where((version) => version.point.name != null);
      if (named.any(
        (version) => version.point.name!.toLowerCase() == label.toLowerCase(),
      )) {
        throw const WorkspaceStoreException(
          'A checkpoint already has that name.',
        );
      }
      final totalBytes = named.fold(
        current.bytes,
        (sum, entry) => sum + entry.bytes,
      );
      if (named.length >= _namedLimit || totalBytes > _namedBytes) {
        throw const WorkspaceStoreException(
          'Named checkpoints reached their storage limit.',
        );
      }
      final renamed = _withName(current, label);
      transaction.put(_headKey, _encodeHead([renamed, ...versions.skip(1)]));
      transaction.finish(renamed.point);
    });
  }, write: true);

  @override
  Future<void> removeHistoryPointName(
    int revision, {
    required int expectedRevision,
  }) => _database.transact((transaction) {
    _head(transaction, (versions) {
      verifyRevision(expectedRevision, versions.first.point.revision);
      _findPoint(versions, revision);
      _retainHistory(transaction, [
        for (final version in versions)
          version.point.revision == revision
              ? _withName(version, null)
              : version,
      ]);
      transaction.finish(null);
    });
  }, write: true);

  @override
  Future<WorkspaceBackupPreview> previewHistoryPoint(int revision) async {
    final snapshot = await _database.transact<WorkspaceRevision>((transaction) {
      _head(transaction, (versions) {
        _version(
          transaction,
          _findPoint(versions, revision),
          transaction.finish,
        );
      });
    });
    return WorkspaceBackupPreview(
      snapshot: snapshot.snapshot,
      sourceRevision: snapshot.revision,
      counts: validateSnapshot(snapshot.snapshot),
    );
  }

  Future<({WorkspaceRevision current, WorkspaceRevision source})> _pair(
    int revision,
    int? expectedRevision,
  ) => _database.transact((transaction) {
    _head(transaction, (versions) {
      final head = versions.first;
      verifyRevision(expectedRevision, head.point.revision);
      final source = _findPoint(versions, revision);
      _version(transaction, head, (current) {
        if (identical(head, source)) {
          transaction.finish((current: current, source: current));
        } else {
          _version(transaction, source, (earlier) {
            transaction.finish((current: current, source: earlier));
          });
        }
      });
    });
  });

  @override
  Future<WorkspaceHistoryDiff> diffHistoryPoint(
    int sourceRevision, {
    int offset = 0,
    int limit = 100,
    int? expectedRevision,
  }) async {
    final pair = await _pair(sourceRevision, expectedRevision);
    return diffWorkspaceHistory(
      current: pair.current,
      source: pair.source,
      offset: offset,
      limit: limit,
    );
  }

  @override
  Future<WorkspaceHistorySelectionPreview> previewHistorySelection({
    required int sourceRevision,
    required int expectedRevision,
    required Set<WorkspaceHistoryRecordKey> records,
  }) async {
    final selected = Set<WorkspaceHistoryRecordKey>.of(records);
    final pair = await _pair(sourceRevision, expectedRevision);
    return previewWorkspaceHistorySelection(
      current: pair.current,
      source: pair.source,
      selected: selected,
    );
  }

  @override
  Future<void> close() => _database.close();
}

typedef _Version = ({WorkspaceHistoryPoint point, int bytes});

String _versionKey(int revision) => 'version:$revision';
String _operationKey(String id) => 'operation:$id';

String _encodeVersion(WorkspaceSnapshot snapshot) =>
    jsonEncode(snapshotFields(snapshot));

_Version _newPoint(int revision, String encoded, String kind) => (
  point: WorkspaceHistoryPoint(
    revision: revision,
    recordedAt: DateTime.now().toUtc(),
    kind: kind,
  ),
  // IndexedDB stores JavaScript strings. This is a conservative logical size.
  bytes: encoded.length * 2,
);

_Version _withName(_Version version, String? name) => (
  point: WorkspaceHistoryPoint(
    revision: version.point.revision,
    recordedAt: version.point.recordedAt,
    kind: version.point.kind,
    name: name,
  ),
  bytes: version.bytes,
);

String _encodeHead(List<_Version> versions) => jsonEncode({
  'schema': 1,
  'versions': [
    for (final version in versions)
      {
        'revision': version.point.revision,
        'recordedAt': version.point.recordedAt.toIso8601String(),
        'kind': version.point.kind,
        'name': ?version.point.name,
        'bytes': version.bytes,
      },
  ],
});

void _head<T>(
  IndexedDbRecordTransaction<T> transaction,
  void Function(List<_Version>) receive,
) {
  transaction.get(_headKey, (raw) {
    if (raw == null) {
      throw const WorkspaceStoreException('The workspace is uninitialized.');
    }
    final data = jsonObject(
      decodeJson(raw, 'workspace head'),
      'workspace head',
    );
    final points = data['versions'];
    if (data['schema'] != 1 || points is! List || points.isEmpty) {
      throw const FormatException('Invalid browser workspace history.');
    }
    final versions = <_Version>[];
    for (final entry in points) {
      final fields = jsonObject(entry, 'workspace version');
      final bytes = fields['bytes'];
      final revision = positiveRevision(fields['revision']);
      if (bytes is! int ||
          bytes < 1 ||
          (versions.isNotEmpty && revision >= versions.last.point.revision)) {
        throw const FormatException('Invalid browser workspace version.');
      }
      versions.add((
        point: WorkspaceHistoryPoint(
          revision: revision,
          recordedAt: DateTime.parse(stringField(fields, 'recordedAt')),
          kind: stringField(fields, 'kind'),
          name: fields['name'] == null ? null : stringField(fields, 'name'),
        ),
        bytes: bytes,
      ));
    }
    receive(versions);
  });
}

_Version _findPoint(List<_Version> versions, int revision) =>
    versions
        .where((version) => version.point.revision == revision)
        .firstOrNull ??
    (throw const WorkspaceStoreException('This history point is unavailable.'));

void _version<T>(
  IndexedDbRecordTransaction<T> transaction,
  _Version version,
  void Function(WorkspaceRevision) receive,
) {
  transaction.get(_versionKey(version.point.revision), (raw) {
    if (raw == null || raw.length * 2 != version.bytes) {
      throw const WorkspaceStoreException(
        'This workspace version is incomplete.',
      );
    }
    receive(
      WorkspaceRevision(
        revision: version.point.revision,
        snapshot: snapshotFromFields(
          jsonObject(decodeJson(raw, 'workspace version'), 'workspace version'),
        ),
      ),
    );
  });
}

void _retainHistory<T>(
  IndexedDbRecordTransaction<T> transaction,
  List<_Version> versions,
) {
  final retained = <_Version>[versions.first];
  var automaticCount = 0;
  var automaticBytes = 0;
  for (final version in versions.skip(1)) {
    if (version.point.name != null) {
      retained.add(version);
    } else if (automaticCount < _automaticLimit &&
        version.bytes <= _automaticBytes - automaticBytes) {
      automaticCount++;
      automaticBytes += version.bytes;
      retained.add(version);
    } else {
      transaction.delete(_versionKey(version.point.revision));
    }
  }
  transaction.put(_headKey, _encodeHead(retained));
}
