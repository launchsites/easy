import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'media_backup_contracts.dart';
import 'media_frame_crypto.dart';

Future<MediaFrameCipher> openMediaFrameCipher(
  Uint8List header,
  String passphrase, {
  required bool decrypt,
}) => _FrameCipher.open(header, passphrase, decrypt: decrypt);

final class _FrameCipher implements MediaFrameCipher {
  final _responses = ReceivePort();
  final _ready = Completer<SendPort>();
  final _exited = Completer<void>();
  SendPort? _requests;
  Completer<Uint8List>? _pending;
  Isolate? _worker;
  var _closed = false;

  static Future<_FrameCipher> open(
    Uint8List header,
    String passphrase, {
    required bool decrypt,
  }) async {
    final cipher = _FrameCipher();
    cipher._responses.listen(cipher._receive);
    try {
      final worker = Isolate.spawn(
        _startFrameWorker,
        (header, passphrase, decrypt, cipher._responses.sendPort),
        onError: cipher._responses.sendPort,
        onExit: cipher._responses.sendPort,
        debugName: 'easy-media-backup-cipher',
      );
      final started = await Future.wait<Object>([
        cipher._ready.future,
        worker,
      ], eagerError: true);
      cipher._requests = started.first as SendPort;
      cipher._worker = started.last as Isolate;
      return cipher;
    } catch (_) {
      await cipher.close();
      rethrow;
    }
  }

  @override
  Future<Uint8List> process(Uint8List data, {required bool finalFrame}) {
    if (_closed || _pending != null || _requests == null) {
      throw const WorkspaceMediaBackupException(
        'The media backup cipher is unavailable.',
      );
    }
    final pending = Completer<Uint8List>();
    _pending = pending;
    _requests!.send((TransferableTypedData.fromList([data]), finalFrame));
    return pending.future;
  }

  void _receive(Object? message) {
    switch (message) {
      case SendPort port:
        _ready.complete(port);
      case TransferableTypedData result:
        final pending = _pending;
        _pending = null;
        pending?.complete(result.materialize().asUint8List());
      case WorkspaceMediaBackupException() ||
          WorkspaceMediaBackupAuthenticationException():
        final pending = _pending;
        _pending = null;
        if (_ready.isCompleted) {
          pending?.completeError(message!);
        } else {
          _ready.completeError(message!);
        }
      case null || List<dynamic> _:
        final error = const WorkspaceMediaBackupException(
          'The media backup cipher stopped.',
        );
        if (!_ready.isCompleted) _ready.completeError(error);
        _pending?.completeError(error);
        _pending = null;
        if (!_exited.isCompleted) _exited.complete();
        _requests = null;
        _responses.close();
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final port = _requests;
    if (port != null) {
      port.send(null);
      try {
        await _exited.future.timeout(const Duration(seconds: 5));
      } on TimeoutException {
        _worker?.kill();
      }
    }
    _responses.close();
  }
}

Future<void> _startFrameWorker(
  (Uint8List, String, bool, SendPort) configuration,
) async {
  final (header, passphrase, decrypt, replies) = configuration;
  final MediaFrameCryptor cryptor;
  try {
    cryptor = await MediaFrameCryptor.open(
      header,
      passphrase,
      decrypt: decrypt,
    );
  } on WorkspaceMediaBackupException catch (error) {
    replies.send(error);
    return;
  }
  final requests = ReceivePort();
  replies.send(requests.sendPort);
  try {
    await for (final message in requests) {
      if (message == null) break;
      final (input, finalFrame) = message as (TransferableTypedData, bool);
      final bytes = input.materialize().asUint8List();
      try {
        final result = await cryptor.process(bytes, finalFrame: finalFrame);
        replies.send(TransferableTypedData.fromList([result]));
      } on WorkspaceMediaBackupAuthenticationException catch (error) {
        replies.send(error);
        break;
      } on WorkspaceMediaBackupException catch (error) {
        replies.send(error);
        break;
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
      if (finalFrame) break;
    }
  } finally {
    await cryptor.close();
    requests.close();
  }
}
