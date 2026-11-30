import 'package:shared_preferences/shared_preferences.dart';
import 'package:web/web.dart' as web;

import 'note_draft_storage.dart';

NoteDraftStorage openDraftStorage(SharedPreferencesAsync _) =>
    const _BrowserNoteDraftStorage();

class _BrowserNoteDraftStorage implements NoteDraftStorage {
  const _BrowserNoteDraftStorage();

  // Checkpoint the input in the same browser turn that delivered the edit.
  @override
  Future<void> write(String key, String value) =>
      Future.sync(() => web.window.localStorage.setItem(key, value));

  @override
  Future<Map<String, String>> read(String prefix) => Future.sync(() {
    final storage = web.window.localStorage;
    return {
      for (var index = 0; index < storage.length; index++)
        if (storage.key(index) case final key? when key.startsWith(prefix))
          key: ?storage.getItem(key),
    };
  });

  @override
  Future<bool> removeIfEqual(String key, String value) => Future.sync(() {
    final storage = web.window.localStorage;
    if (storage.getItem(key) != value) return false;
    storage.removeItem(key);
    return true;
  });
}
