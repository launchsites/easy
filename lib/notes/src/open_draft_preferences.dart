import 'package:shared_preferences/shared_preferences.dart';

import 'note_draft_storage.dart';

NoteDraftStorage openDraftStorage(SharedPreferencesAsync preferences) =>
    _PreferenceNoteDraftStorage(preferences);

// Serialize local platform requests across editor instances in this isolate.
Future<void>? _writes;

class _PreferenceNoteDraftStorage implements NoteDraftStorage {
  const _PreferenceNoteDraftStorage(this._preferences);

  final SharedPreferencesAsync _preferences;

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = (_writes ?? Future<void>.value()).then((_) => operation());
    late final Future<void> tail;
    void release() {
      if (identical(_writes, tail)) _writes = null;
    }

    tail = result.then<void>(
      (_) => release(),
      onError: (Object _) => release(),
    );
    _writes = tail;
    return result;
  }

  @override
  Future<void> write(String key, String value) =>
      _serialize(() => _preferences.setString(key, value));

  @override
  Future<Map<String, String>> read(String prefix) => _serialize(() async {
    final keys = (await _preferences.getKeys())
        .where((key) => key.startsWith(prefix))
        .toSet();
    if (keys.isEmpty) return const {};
    final values = await _preferences.getAll(allowList: keys);
    return {
      for (final MapEntry(key: key, value: value) in values.entries)
        if (value is String) key: value,
    };
  });

  @override
  Future<bool> removeIfEqual(String key, String value) => _serialize(() async {
    if (await _preferences.getString(key) != value) return false;
    await _preferences.remove(key);
    return true;
  });
}
