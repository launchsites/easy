import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../../storage/src/indexed_db_records.dart';
import 'search_preferences_storage_stub.dart' as fallback;

const _database = 'easy.search.preferences.v1';

bool get _supportsIndexedDb => web.window.hasProperty('indexedDB'.toJS).toDart;

Future<String?> _read(IndexedDbRecords store, String key) =>
    store.transact((tx) => tx.get(key, tx.finish));

Future<String?> readSearchPreferences(
  String key,
  Future<String?> Function() readLegacy,
) async {
  if (!_supportsIndexedDb) return readLegacy();
  final store = await openIndexedDbRecords(_database);
  try {
    return await _read(store, key) ?? await readLegacy();
  } finally {
    await store.close();
  }
}

Future<String> updateSearchPreferences(
  String key, {
  required Future<String?> Function() readLegacy,
  required Future<void> Function(String) writeLegacy,
  required String Function(String?) update,
}) async {
  if (!_supportsIndexedDb) {
    return fallback.updateSearchPreferences(
      key,
      readLegacy: readLegacy,
      writeLegacy: writeLegacy,
      update: update,
    );
  }
  final store = await openIndexedDbRecords(_database);
  try {
    // SharedPreferences can only be awaited before opening the transaction.
    // A value already committed by another tab always wins over this seed.
    final legacy = await _read(store, key) == null ? await readLegacy() : null;
    return await store.transact((tx) {
      tx.get(key, (current) {
        final next = update(current ?? legacy);
        tx.put(key, next);
        tx.finish(next);
      });
    }, write: true);
  } finally {
    await store.close();
  }
}
