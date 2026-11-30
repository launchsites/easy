import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'attachment_contracts.dart';
import 'attachment_media.dart';
import 'indexed_db_records.dart';

bool get mediaAttachmentsAvailable => web.window.isSecureContext;

bool get voiceRecordingAvailable =>
    mediaAttachmentsAvailable &&
    web.window.navigator.hasProperty('mediaDevices'.toJS).toDart;

Future<AttachmentStore?> openDefaultAttachmentStore({
  String? directoryPath,
  required AttachmentLimits limits,
}) async {
  if (directoryPath != null) {
    throw const AttachmentStoreException(
      'An attachment directory requires a native workspace.',
    );
  }
  if (!mediaAttachmentsAvailable) return null;
  return openBrowserAttachmentStore(limits: limits);
}

Future<AttachmentStore> openBrowserAttachmentStore({
  required AttachmentLimits limits,
  String databaseName = 'easy.attachments.v1',
}) async =>
    _BrowserAttachmentStore(await openIndexedDbRecords(databaseName), limits);

class _BrowserAttachmentStore implements AttachmentStore {
  _BrowserAttachmentStore(this._database, this._limits);

  final IndexedDbRecords _database;
  final AttachmentLimits _limits;
  final _pending = <Future<void>>{};
  bool _closed = false;

  Future<T> _submit<T>(Future<T> Function() operation) async {
    if (_closed) {
      throw const AttachmentStoreException('The attachment store is closed.');
    }
    final result = Future<T>.sync(operation);
    final pending = result.then<void>((_) {}, onError: (_) {});
    _pending.add(pending);
    try {
      return await result;
    } finally {
      _pending.remove(pending);
    }
  }

  @override
  Future<AttachmentRef> putBytes(
    Uint8List bytes, {
    required AttachmentKind kind,
    String? declaredMimeType,
  }) => _submit(() {
    _checkLength(bytes.length, _limits.forKind(kind));
    return _publish(
      Uint8List.fromList(bytes),
      kind: kind,
      declaredMimeType: declaredMimeType,
    );
  });

  @override
  Future<AttachmentRef> putStream(
    Stream<List<int>> source, {
    required AttachmentKind kind,
    String? declaredMimeType,
    int? expectedLength,
    String? expectedContentId,
  }) => _submit(() async {
    final limit = _limits.forKind(kind);
    if (expectedLength != null) _checkLength(expectedLength, limit);
    if (expectedContentId != null) validateAttachmentId(expectedContentId);
    final bytes = BytesBuilder();
    await for (final chunk in source) {
      if (chunk.length > limit - bytes.length) {
        throw const FormatException('The attachment is too large.');
      }
      if (chunk is! Uint8List &&
          chunk.any((value) => value < 0 || value > 255)) {
        throw const FormatException('The attachment contains invalid bytes.');
      }
      bytes.add(chunk);
    }
    if (expectedLength != null && bytes.length != expectedLength) {
      throw const FormatException(
        'The attachment ended at an unexpected size.',
      );
    }
    _checkLength(bytes.length, limit);
    return _publish(
      bytes.takeBytes(),
      kind: kind,
      declaredMimeType: declaredMimeType,
      expectedContentId: expectedContentId,
    );
  });

  Future<AttachmentRef> _publish(
    Uint8List bytes, {
    required AttachmentKind kind,
    required String? declaredMimeType,
    String? expectedContentId,
  }) async {
    if (declaredMimeType != null && declaredMimeType.length > 512) {
      throw const FormatException('Invalid media type.');
    }
    final format = inspectAttachmentBytes(bytes);
    checkAttachmentType(format, kind, declaredMimeType);
    final id = await _digest(bytes);
    if (expectedContentId != null && expectedContentId != id) {
      throw const AttachmentStoreException(
        'The attachment failed its integrity check.',
      );
    }
    await _database.transact<void>((transaction) {
      transaction.putBytes(id, bytes);
      transaction.finish(null);
    }, write: true);
    return AttachmentRef(id: id, format: format, byteLength: bytes.length);
  }

  @override
  Future<StoredAttachment> read(String id) => _submit(() async {
    validateAttachmentId(id);
    final bytes = await _database.transact<Uint8List?>(
      (transaction) => transaction.getBytes(id, transaction.finish),
    );
    if (bytes == null ||
        bytes.isEmpty ||
        bytes.length > AttachmentLimits.audioByteLimit) {
      throw const AttachmentStoreException('The attachment could not be read.');
    }
    final format = inspectAttachmentBytes(bytes);
    _checkLength(bytes.length, _limits.forKind(format.kind));
    if (await _digest(bytes) != id) {
      throw const AttachmentStoreException(
        'The attachment failed its integrity check.',
      );
    }
    return StoredAttachment(
      ref: AttachmentRef(id: id, format: format, byteLength: bytes.length),
      bytes: bytes,
    );
  });

  @override
  Future<void> close() async {
    _closed = true;
    await Future.wait(_pending.toList());
    await _database.close();
  }
}

Future<String> _digest(Uint8List bytes) async {
  final digest = await web.window.crypto.subtle
      .digest('SHA-256'.toJS, bytes.toJS)
      .toDart;
  if (digest == null || !digest.isA<JSArrayBuffer>()) {
    throw const AttachmentStoreException(
      'The attachment could not be verified.',
    );
  }
  return (digest as JSArrayBuffer).toDart
      .asUint8List()
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
}

void _checkLength(int length, int limit) {
  if (length <= 0 || length > limit) {
    throw const FormatException('The attachment is empty or too large.');
  }
}
