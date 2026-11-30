import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

web.StorageManager? _storageManager() {
  if (!web.window.isSecureContext) return null;
  final storage = web.window.navigator['storage'];
  if (storage == null || !storage.isA<JSObject>()) return null;
  final object = storage as JSObject;
  if (!(object['persist']?.isA<JSFunction>() ?? false) ||
      !(object['persisted']?.isA<JSFunction>() ?? false)) {
    return null;
  }
  return web.window.navigator.storage;
}

Future<bool?> readStoragePersistence() async {
  final storage = _storageManager();
  return storage == null ? null : (await storage.persisted().toDart).toDart;
}

Future<bool?> requestStoragePersistence() async {
  final storage = _storageManager();
  return storage == null ? null : (await storage.persist().toDart).toDart;
}
