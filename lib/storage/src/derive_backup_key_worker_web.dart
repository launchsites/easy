import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

const _assetName = 'easy_backup_kdf_worker.js';

Future<Uint8List?> deriveBackupKeyInWorker(
  Uint8List password,
  Uint8List salt,
) async {
  final web.Worker worker;
  try {
    final url = Uri.parse(web.document.baseURI).resolve(_assetName);
    if (url.origin != web.window.location.origin) return null;
    worker = web.Worker(url.toString().toJS);
  } catch (_) {
    return null;
  }

  final result = Completer<Uint8List?>();
  worker.onmessage = ((web.MessageEvent event) {
    if (result.isCompleted) return;
    final value = event.data;
    if (value != null && value.isA<JSUint8Array>()) {
      final bytes = (value as JSUint8Array).toDart;
      if (bytes.length == 32) {
        result.complete(bytes);
        return;
      }
    }
    result.completeError(
      StateError('The browser could not create a backup key.'),
    );
  }).toJS;
  worker.onerror = ((web.Event event) {
    event.preventDefault();
    if (!result.isCompleted) result.complete(null);
  }).toJS;
  try {
    worker.postMessage(<JSAny>[password.toJS, salt.toJS].toJS);
    return await result.future.timeout(
      const Duration(seconds: 90),
      onTimeout: () =>
          throw TimeoutException('Backup key preparation timed out.'),
    );
  } finally {
    worker.terminate();
  }
}
