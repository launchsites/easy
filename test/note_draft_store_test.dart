import 'dart:io';

import 'package:easy/notes/note_drafts.dart';
import 'package:easy/notes/note_model.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

final _note = NoteItem(
  id: 'note-one',
  title: 'Test note',
  body: 'Original',
  updated: DateTime.utc(2026, 11, 30),
  tags: const ['Test'],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'native journal reopens the latest file and keeps independent writers',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'easy-note-drafts-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getApplicationSupportDirectory') {
          return directory.path;
        }
        throw UnsupportedError(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final preferences = SharedPreferencesAsync();
      final store = openNoteDraftStore(preferences);
      final writer = NoteDraftWriter(store, NoteDraftKind.content);
      final secondWriter = NoteDraftWriter(store, NoteDraftKind.content);
      final baseline = NoteDraft.fingerprint(NoteDraftKind.content, _note);
      final first = writer.checkpoint(
        _note.withContent(title: _note.title, body: 'First'),
        base: baseline,
      );
      final oldVersion = writer.current;
      final latest = writer.checkpoint(
        _note.withContent(title: _note.title, body: 'Latest'),
        base: baseline,
      );
      await first;
      expect(await latest, isTrue);
      expect(
        await secondWriter.checkpoint(
          _note.withContent(title: _note.title, body: 'Different editor'),
          base: baseline,
        ),
        isTrue,
      );
      expect(await writer.acknowledge(oldVersion), isFalse);

      final reopened = openNoteDraftStore(preferences);
      final drafts = (await reopened.read()).drafts;
      expect(
        drafts.map((draft) => draft.note.body),
        unorderedEquals(['Latest', 'Different editor']),
      );
      expect(drafts.map((draft) => draft.id).toSet(), hasLength(2));
      expect(drafts.every((draft) => draft.canApplyTo(_note)), isTrue);
      expect(await writer.discard(), isTrue);
      expect(
        (await reopened.read()).drafts.single.note.body,
        'Different editor',
      );
    },
  );

  test(
    'discard clears an earlier checkpoint after a rejected latest write',
    () async {
      final store = _FaultJournal();
      final writer = NoteDraftWriter(store, NoteDraftKind.complete);
      expect(await writer.checkpoint(_note, base: null), isTrue);
      final persisted = writer.current;
      store.reject = true;
      expect(
        await writer.checkpoint(
          _note.withContent(title: _note.title, body: 'Latest'),
          base: null,
        ),
        isFalse,
      );
      expect((await store.read()).drafts.single.version, persisted!.version);
      expect(await writer.discard(), isTrue);
      expect(writer.current, isNull);
      expect((await store.read()).drafts, isEmpty);
    },
  );
}

final class _FaultJournal implements NoteDraftStore {
  NoteDraft? _stored;
  bool reject = false;

  @override
  Future<NoteDraftRead> read() async =>
      NoteDraftRead(drafts: [?_stored], damaged: 0);

  @override
  Future<bool> remove(NoteDraft draft) async {
    if (_stored?.encode() != draft.encode()) return false;
    _stored = null;
    return true;
  }

  @override
  Future<void> write(NoteDraft draft) async {
    if (reject) throw StateError('Synthetic journal write failure.');
    _stored = draft;
  }
}
