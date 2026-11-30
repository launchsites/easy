import 'dart:io';

import 'package:easy/notes/note_model.dart';
import 'package:easy/notes/note_trash.dart';
import 'package:easy/storage/encrypted_backup.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

final _note = NoteItem(
  id: 'note-one',
  title: 'Studio sketch',
  body: 'Café, checklist, and 🎨',
  updated: DateTime.utc(2026, 11, 24),
  category: 'work',
  noteToSelf: true,
  pinned: true,
  folder: 'Studio',
  tags: const ['draft', 'art'],
  links: const [
    NoteLink(kind: NoteLinkKind.event, id: 'event-one', title: 'Studio'),
  ],
);
final _entry = NoteTrashEntry.capture(_note, at: DateTime.utc(2026, 11, 27));
final _active = WorkspaceData(events: [], tasks: [], notes: [_note]);
final _deleted = _active.withNoteTrash(active: [], deleted: [_entry]);

WorkspaceSnapshot _snapshot(WorkspaceData workspace) => WorkspaceSnapshot(
  workspaceJson: workspace.encode(),
  gymSessionJson: const [],
  workoutPlanJson: const [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  });

  test('older workspaces start without deleted notes and decode can retain a colliding active note', () {
    final old = WorkspaceData.decode(_active.encode());
    expect(old.noteTrash, isEmpty);
    expect(old.sections, isNot(contains(deletedNotesSection)));
    final colliding = _active.withNoteTrash(active: [_note], deleted: [_entry]);
    final restored = WorkspaceData.decode(colliding.encode());
    expect(restored.notes.single.toJson(), _note.toJson());
    expect(restored.noteTrash.single.toJson(), _entry.toJson());
    expect(
      restored
          .withNoteTrash(active: [restored.notes.single], deleted: [])
          .encode(),
      _active.encode(),
    );
  });

  test(
    'invalid archived entries cannot replace a valid preference workspace',
    () async {
      final store = await openPreferenceWorkspaceStore(
        preferences: SharedPreferencesAsync(),
        readLegacy: () async => _snapshot(_deleted),
      );
      addTearDown(store.close);
      final before = await store.read();
      final row = _entry.toJson();
      for (final invalid in [
        'invalid list',
        [row, row],
        [
          {...row, 'id': ''},
        ],
        [
          {...row, 'deletedAt': '2026-11-27T00:00:00'},
        ],
        [
          {...row, 'deletedAt': '2026-11-40T00:00:00.000Z'},
        ],
        [
          {
            ...row,
            'note': {'id': 'x', 'title': 'Incomplete'},
          },
        ],
      ]) {
        await expectLater(
          store.save(
            WorkspaceMutation.workspace(
              _active.withSection(deletedNotesSection, invalid).encode(),
            ),
            expectedRevision: before.revision,
          ),
          throwsFormatException,
        );
        final retained = await store.read();
        expect(retained.revision, before.revision);
        expect(retained.snapshot.workspaceJson, before.snapshot.workspaceJson);
      }
    },
  );

  test('encrypted backup transfers exact trash bytes from SQLite to a preference workspace', () async {
    final dir = await Directory.systemTemp.createTemp('easy-note-trash-');
    addTearDown(() => dir.delete(recursive: true));
    final native = await openWorkspaceStore(
      preferences: SharedPreferencesAsync(),
      databasePath: dir.uri.resolve('workspace.sqlite').toFilePath(),
      readLegacy: () async => _snapshot(_active),
    );
    addTearDown(native.close);
    final seed = await native.read();
    final deleted = await native.save(
      WorkspaceMutation.workspace(_deleted.encode()),
      expectedRevision: seed.revision,
    );
    const password = 'distanced archive figure eighty';
    final backup = await native.createEncryptedBackup(password);

    final target = await openPreferenceWorkspaceStore(
      preferences: SharedPreferencesAsync(),
      key: 'easy.note-trash.backup-test',
      readLegacy: () async => _snapshot(_active),
    );
    addTearDown(target.close);
    final preview = await target.previewEncryptedBackup(backup, password);
    expect(preview.counts.notes, 0);
    expect(preview.counts.deletedNotes, 1);
    expect(preview.snapshot.workspaceJson, deleted.snapshot.workspaceJson);

    final targetBefore = await target.read();
    final restored = await target.restoreBackup(
      preview,
      expectedRevision: targetBefore.revision,
    );
    expect(
      WorkspaceData.decode(restored.snapshot.workspaceJson).noteTrash.single
          .toJson(),
      _entry.toJson(),
    );
    final recovery = await target.previewBackup(
      (await target.readRecoveryBackup())!,
    );
    expect(recovery.counts.notes, 1);
    expect(recovery.counts.deletedNotes, 0);
    expect(
      recovery.snapshot.workspaceJson,
      targetBefore.snapshot.workspaceJson,
    );
  });
}
