import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'attachment_contracts.dart';
import 'attachment_media.dart';
import 'backup_password.dart';
import 'contracts.dart';
import 'media_backup_contracts.dart';
import 'media_backup_frames.dart';
import 'media_backup_manifest.dart';
import 'media_staging_contracts.dart';
import 'snapshot_codec.dart';

const _unavailable = WorkspaceMediaBackupException(
  'Temporary media-file review needs native file storage.',
);

var _busy = false;

Future<WorkspaceMediaBackupFile> createMediaBackup({
  required WorkspaceStore store,
  required AttachmentStore attachments,
  required String passphrase,
  required WorkspaceMediaBackupLimits limits,
  required String? scratchDirectory,
}) => _job(() async {
  _checkOptions(passphrase, limits, scratchDirectory);
  final saved = await store.read();
  final backup = encodeBackup(saved);
  final manifest = MediaBackupManifest.fromSnapshot(saved, backup, limits);
  final encodedManifest = utf8.encode(manifest.encode());
  if (encodedManifest.length > mediaManifestByteLimit) {
    throw const FormatException('The media backup manifest is too large.');
  }
  final maximum = _archiveLimit(limits);
  if (backup.length + manifest.totalMediaBytes + encodedManifest.length >
      maximum) {
    throw _tooLarge;
  }

  final output = BytesBuilder(copy: false);
  final writer = await MediaFrameWriter.open(
    passphrase,
    write: (bytes) {
      if (bytes.length > maximum - output.length) throw _tooLarge;
      output.add(bytes);
    },
  );
  try {
    final size = ByteData(4)..setUint32(0, encodedManifest.length);
    await writer.add(size.buffer.asUint8List());
    await writer.add(encodedManifest);
    await writer.add(backup);
    for (final expected in manifest.attachments) {
      final loaded = await attachments.read(expected.id);
      if (!sameMediaReference(loaded.ref, expected)) {
        throw const FormatException(
          'The original attachment metadata changed.',
        );
      }
      await copyVerifiedMediaBytes(
        Stream.value(loaded.bytes),
        length: expected.byteLength,
        digest: expected.id,
        write: writer.add,
      );
    }
    await writer.finish();
    return _BrowserMediaFile(output.takeBytes());
  } finally {
    await writer.close();
  }
});

Future<WorkspaceMediaBackupPreview> previewMediaBackup({
  required WorkspaceStore store,
  required Stream<List<int>> source,
  required String passphrase,
  required WorkspaceMediaBackupLimits limits,
  required String? scratchDirectory,
}) => _job(() async {
  _checkOptions(passphrase, limits, scratchDirectory);
  final expected = (await store.read()).revision;
  final encrypted = BytesBuilder();
  final maximum = _archiveLimit(limits);
  final reader = await MediaFrameReader.open(
    source.map((chunk) {
      if (chunk.length > maximum - encrypted.length) throw _tooLarge;
      encrypted.add(chunk);
      return chunk;
    }),
    passphrase,
  );
  try {
    final (manifest, identity) = await _manifest(reader, limits);
    final workspace = await _readVerified(
      reader,
      manifest.backupLength,
      manifest.backupDigest,
    );
    final backup = await store.previewBackup(workspace);
    verifyMediaManifestReferences(
      backup.snapshot.workspaceJson,
      manifest,
      limits,
    );
    for (final expected in manifest.attachments) {
      final bytes = await _readVerified(
        reader,
        expected.byteLength,
        expected.id,
      );
      try {
        if (inspectAttachmentBytes(bytes) != expected.format) {
          throw const FormatException(
            'A media file uses a different format than its manifest.',
          );
        }
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
    }
    await reader.expectEnd();
    return _BrowserMediaPreview(
      store,
      backup,
      manifest,
      identity,
      expected,
      encrypted.takeBytes(),
      passphrase,
      limits,
    );
  } finally {
    await reader.close();
  }
});

Future<WorkspaceRevision> restoreMediaBackup({
  required WorkspaceStore store,
  required AttachmentStore attachments,
  required WorkspaceMediaBackupPreview preview,
}) => _job(() async {
  if (preview is! _BrowserMediaPreview || !identical(preview._store, store)) {
    throw const WorkspaceMediaBackupException(
      'Open this media backup in the current workspace first.',
    );
  }
  final archive = preview._archive;
  final passphrase = preview._passphrase;
  if (archive == null || passphrase == null) {
    throw const WorkspaceMediaBackupException(
      'This backup preview is closed. Open the backup again.',
    );
  }
  final id = 'media-restore-${preview._identity}-${preview.expectedRevision}';
  final current = await store.read();
  if (current.revision > preview.expectedRevision) {
    return store.restoreBackup(
      preview.backup,
      expectedRevision: preview.expectedRevision,
      operationId: id,
    );
  }
  verifyRevision(preview.expectedRevision, current.revision);

  final reader = await MediaFrameReader.open(Stream.value(archive), passphrase);
  try {
    final (manifest, identity) = await _manifest(reader, preview._limits);
    if (identity != preview._identity) {
      throw const WorkspaceMediaBackupException(
        'The reviewed archive changed. Open the backup again.',
      );
    }
    await copyVerifiedMediaBytes(
      reader.take(manifest.backupLength),
      length: manifest.backupLength,
      digest: manifest.backupDigest,
      write: (_) async {},
    );
    for (final expected in manifest.attachments) {
      final written = await attachments.putStream(
        reader.take(expected.byteLength),
        kind: expected.format.kind,
        declaredMimeType: expected.mimeType,
        expectedLength: expected.byteLength,
        expectedContentId: expected.id,
      );
      if (!sameMediaReference(written, expected)) {
        throw const FormatException(
          'The verified attachment could not be saved.',
        );
      }
    }
    await reader.expectEnd();
    return await store.restoreBackup(
      preview.backup,
      expectedRevision: preview.expectedRevision,
      operationId: id,
    );
  } finally {
    await reader.close();
  }
});

Future<MediaStagingCleanupPreview> previewInterruptedBackupFiles({
  String? scratchDirectory,
}) async => throw _unavailable;

Future<MediaStagingCleanupResult> removeInterruptedBackupFiles(
  MediaStagingCleanupPreview preview, {
  String? scratchDirectory,
}) async => throw _unavailable;

const _tooLarge = WorkspaceMediaBackupException(
  'The media backup exceeds the browser limit of 128 MB.',
);

int _archiveLimit(WorkspaceMediaBackupLimits limits) => math.min(
  WorkspaceMediaBackupLimits.maximumBrowserArchiveBytes,
  mediaArchiveLengthLimit(limits),
);

void _checkOptions(
  String passphrase,
  WorkspaceMediaBackupLimits limits,
  String? scratchDirectory,
) {
  if (scratchDirectory != null) throw _unavailable;
  validateBackupPassphrase(passphrase);
  limits.validate();
}

Future<T> _job<T>(Future<T> Function() run) async {
  if (_busy) {
    throw const WorkspaceMediaBackupException(
      'Another media backup operation is still running.',
    );
  }
  _busy = true;
  try {
    return await run();
  } finally {
    _busy = false;
  }
}

Future<(MediaBackupManifest, String)> _manifest(
  MediaFrameReader reader,
  WorkspaceMediaBackupLimits limits,
) async {
  final size = ByteData.sublistView(await reader.read(4)).getUint32(0);
  if (size < 1 || size > mediaManifestByteLimit) {
    throw const FormatException('Invalid media backup manifest size.');
  }
  final encoded = await reader.read(size);
  final manifest = MediaBackupManifest.decode(encoded, limits);
  if (manifest.backupLength + manifest.totalMediaBytes + size >
      _archiveLimit(limits)) {
    throw _tooLarge;
  }
  return (manifest, sha256.convert(encoded).toString());
}

Future<Uint8List> _readVerified(
  MediaFrameReader reader,
  int length,
  String digest,
) async {
  final result = await reader.read(length);
  if (sha256.convert(result).toString() != digest) {
    result.fillRange(0, result.length, 0);
    throw const FormatException('A media backup checksum does not match.');
  }
  return result;
}

final class _BrowserMediaFile implements WorkspaceMediaBackupFile {
  _BrowserMediaFile(Uint8List archive)
    : _archive = archive,
      byteLength = archive.length,
      suggestedName =
          'easy-media-${DateTime.now().toIso8601String().split('T').first}.easybackup';

  Uint8List? _archive;

  @override
  String? get nativePath => null;

  @override
  final int byteLength;

  @override
  final String suggestedName;

  @override
  Stream<List<int>> openRead() {
    final archive = _archive;
    if (archive == null) {
      throw const WorkspaceMediaBackupException('This backup file is closed.');
    }
    return Stream.value(archive);
  }

  @override
  Future<void> close() async => _archive = null;
}

final class _BrowserMediaPreview implements WorkspaceMediaBackupPreview {
  _BrowserMediaPreview(
    this._store,
    this.backup,
    this._manifest,
    this._identity,
    this.expectedRevision,
    this._archive,
    this._passphrase,
    this._limits,
  );

  final WorkspaceStore _store;
  final MediaBackupManifest _manifest;
  final String _identity;
  final WorkspaceMediaBackupLimits _limits;
  Uint8List? _archive;
  String? _passphrase;

  @override
  final WorkspaceBackupPreview backup;

  @override
  final int expectedRevision;

  @override
  List<AttachmentRef> get attachments => _manifest.attachments;

  @override
  int get mediaBytes => _manifest.totalMediaBytes;

  @override
  Future<void> close() async {
    _archive = null;
    _passphrase = null;
  }
}
