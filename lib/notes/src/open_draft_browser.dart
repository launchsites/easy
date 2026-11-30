import 'dart:js_interop';

import 'package:shared_preferences/shared_preferences.dart';

import 'note_draft_storage.dart';

NoteDraftStorage openDraftStorage(SharedPreferencesAsync _) =>
    const _BrowserNoteDraftStorage();

@JS('localStorage')
external _BrowserStorage get _localStorage;

extension type _BrowserStorage(JSObject _) implements JSObject {
  external int get length;
  external String? key(int index);
  external String? getItem(String key);
  external void setItem(String key, String value);
  external void removeItem(String key);
}

class _BrowserNoteDraftStorage implements NoteDraftStorage {
  const _BrowserNoteDraftStorage();

  // Checkpoint the input in the same browser turn that delivered the edit.
  @override
  Future<void> write(String key, String value) =>
      Future.sync(() => _localStorage.setItem(key, value));

  @override
  Future<Map<String, String>> read(String prefix) => Future.sync(() {
    final storage = _localStorage;
    return {
      for (var index = 0; index < storage.length; index++)
        if (storage.key(index) case final key? when key.startsWith(prefix))
          key: ?storage.getItem(key),
    };
  });

  @override
  Future<bool> removeIfEqual(String key, String value) => Future.sync(() {
    final storage = _localStorage;
    if (storage.getItem(key) != value) return false;
    storage.removeItem(key);
    return true;
  });
}
