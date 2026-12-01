import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'search_models.dart';
import 'src/search_preferences_storage_stub.dart'
    if (dart.library.js_interop) 'src/search_preferences_storage_web.dart'
    as storage;

const _preferencesKey = 'easy.search.v1';
Future<void>? _pendingWrite;

final class SearchPreferencesStore {
  const SearchPreferencesStore(this._preferences);

  final SharedPreferencesAsync _preferences;

  Future<String?> _readLegacy() => _preferences.getString(_preferencesKey);

  static SearchPreferences _decode(String? raw) => raw == null
      ? SearchPreferences()
      : SearchPreferences.fromJson(jsonDecode(raw) as Map<String, dynamic>);

  Future<SearchPreferences> read() async => _decode(
    await storage.readSearchPreferences(_preferencesKey, _readLegacy),
  );

  /// Apply one favourite or recent intent to the latest saved preferences.
  /// A damaged preference snapshot remains intact.
  Future<SearchPreferences> update(
    SearchPreferences Function(SearchPreferences) apply,
  ) {
    final write = (_pendingWrite ?? Future<void>.value()).then((_) async {
      final saved = await storage.updateSearchPreferences(
        _preferencesKey,
        readLegacy: _readLegacy,
        writeLegacy: (value) => _preferences.setString(_preferencesKey, value),
        update: (current) => jsonEncode(apply(_decode(current)).toJson()),
      );
      return _decode(saved);
    });
    late final Future<void> tail;
    void release() {
      if (identical(_pendingWrite, tail)) _pendingWrite = null;
    }

    tail = write.then<void>((_) => release(), onError: (Object _) => release());
    _pendingWrite = tail;
    return write;
  }
}
