import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'note_draft_storage.dart';

NoteDraftStorage openDraftStorage(SharedPreferencesAsync _) =>
    _NativeNoteDraftStorage();

Future<void>? _writes;
var _temporaryId = 0;

class _NativeNoteDraftStorage implements NoteDraftStorage {
  late final _directory = getApplicationSupportDirectory().then(
    (root) => Directory.fromUri(root.uri.resolve('easy/note-drafts/')),
  );
  final _queuedWrites = <String, Object>{};

  Future<T> _serialize<T>(Future<T> Function(Directory directory) operation) {
    final result = (_writes ?? Future<void>.value()).then(
      (_) async => operation(await _directory),
    );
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

  File _file(Directory directory, String key) =>
      File.fromUri(directory.uri.resolve(key));

  @override
  Future<void> write(String key, String value) {
    final ticket = Object();
    _queuedWrites[key] = ticket;
    return _serialize((directory) async {
      if (!identical(_queuedWrites[key], ticket)) return;
      _queuedWrites.remove(key);
      await directory.create(recursive: true);
      final target = _file(directory, key);
      final pending = _file(directory, '$key.pending-$pid-${_temporaryId++}');
      try {
        await pending.writeAsString(value, flush: true);
        await pending.rename(target.path);
      } finally {
        if (await pending.exists()) await pending.delete();
      }
    });
  }

  @override
  Future<Map<String, String>> read(String prefix) =>
      _serialize((directory) async {
        if (!await directory.exists()) return const {};
        final result = <String, String>{};
        await for (final entry in directory.list(followLinks: false)) {
          if (entry is! File) continue;
          final key = entry.uri.pathSegments.last;
          if (!key.startsWith(prefix) || key.contains('.pending-')) continue;
          try {
            result[key] = await entry.readAsString();
          } on FormatException {
            result[key] = '';
          }
        }
        return result;
      });

  @override
  Future<bool> removeIfEqual(String key, String value) =>
      _serialize((directory) async {
        final file = _file(directory, key);
        if (!await file.exists() || await file.readAsString() != value) {
          return false;
        }
        await file.delete();
        return true;
      });
}
