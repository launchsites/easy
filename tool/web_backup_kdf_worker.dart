import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:easy/storage/src/backup_key_derivation.dart';
import 'package:web/web.dart' as web;

@JS('self')
external web.DedicatedWorkerGlobalScope get _worker;

void main() {
  _worker.onmessage = ((web.MessageEvent event) {
    unawaited(_derive(event.data));
  }).toJS;
}

Future<void> _derive(JSAny? message) async {
  Uint8List? password;
  Uint8List? key;
  try {
    if (message == null || !message.isA<JSArray>()) {
      throw const FormatException('Invalid key request.');
    }
    final values = (message as JSArray<JSAny?>).toDart;
    if (values.length != 2) throw const FormatException('Invalid key request.');
    password = (values[0] as JSUint8Array).toDart;
    final salt = (values[1] as JSUint8Array).toDart;
    if (password.isEmpty || password.length > 1024 || salt.length != 16) {
      throw const FormatException('Invalid key input.');
    }
    key = await deriveBackupKeyBytes(password, salt);
    _worker.postMessage(key.toJS);
  } catch (_) {
    _worker.postMessage(null);
  } finally {
    password?.fillRange(0, password.length, 0);
    key?.fillRange(0, key.length, 0);
    _worker.close();
  }
}
