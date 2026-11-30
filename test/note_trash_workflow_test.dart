import 'package:easy/main.dart';
import 'package:easy/notes/note_model.dart';
import 'package:easy/notes/note_trash.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

const _key = 'easy.test.note-trash';
const _title = 'Handoff reference';
final _note = NoteItem(
  id: 'note-handoff',
  title: _title,
  body: 'Original body. Complete [the review](easy:task/t-review).',
  updated: DateTime.utc(2026, 11, 24, 9),
  category: 'work',
  noteToSelf: true,
  pinned: true,
  folder: 'Studio',
  tags: ['handoff', 'research'],
  links: const [
    NoteLink(kind: NoteLinkKind.task, id: 't-review', title: 'Review'),
  ],
);

void main() {
  testWidgets(
    'a rejected move keeps the note and the archive restores after reload',
    (tester) async {
      final workspace = await _WorkspaceFixture.open(tester);
      await workspace.openNote();
      final before = await workspace.store.read();
      workspace.preferences.rejectNextWrite = true;
      await _move(tester);

      expect(
        find.text('The note could not be moved to Recently Deleted.'),
        findsOneWidget,
      );
      expect(find.byTooltip('Close details').hitTestable(), findsOneWidget);
      expect(
        (await workspace.store.read()).snapshot.workspaceJson,
        before.snapshot.workspaceJson,
      );
      expect((await workspace.store.read()).revision, before.revision);

      await _snackAction(tester, 'Retry');
      expect(find.byTooltip('Close details'), findsNothing);
      final after = await workspace.store.read();
      expect(after.revision, before.revision + 1);
      final archived = WorkspaceData.decode(after.snapshot.workspaceJson);
      expect(archived.notes, isEmpty);
      expect(archived.noteTrash.single.note.toJson(), _note.toJson());
      expect(archived.noteTrash.single.deletedAt.isUtc, isTrue);

      await workspace.restart();
      expect(find.text(_title), findsNothing);
      final retained = await workspace.store.read();
      expect(retained.snapshot.workspaceJson, after.snapshot.workspaceJson);
      expect(retained.revision, after.revision);
      await _openTrash(tester);
      expect(find.text(_title).hitTestable(), findsOneWidget);
      await tester.tap(find.text('Restore').hitTestable());
      await tester.pumpAndSettle();
      final restored = WorkspaceData.decode(
        (await workspace.store.read()).snapshot.workspaceJson,
      );
      expect(restored.noteTrash, isEmpty);
      expect(restored.notes.single.toJson(), _note.toJson());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed undo preserves the archive and a stale undo cannot restore a later deletion',
    (tester) async {
      final workspace = await _WorkspaceFixture.open(tester);
      await workspace.openNote();
      await _move(tester);
      final first = await workspace.store.read();
      final firstArchive = WorkspaceData.decode(first.snapshot.workspaceJson)
          .noteTrash
          .single;
      final oldUndo = tester
          .widget<SnackBarAction>(
            find.widgetWithText(SnackBarAction, 'Undo').hitTestable(),
          )
          .onPressed;

      workspace.preferences.rejectNextWrite = true;
      await _snackAction(tester, 'Undo');
      expect(find.text('The note could not be restored.'), findsOneWidget);
      expect(
        (await workspace.store.read()).snapshot.workspaceJson,
        first.snapshot.workspaceJson,
      );
      expect((await workspace.store.read()).revision, first.revision);

      await _snackAction(tester, 'Retry');
      expect(find.text(_title).hitTestable(), findsOneWidget);
      final restored = await workspace.store.read();
      expect(restored.revision, first.revision + 1);
      expect(
        WorkspaceData.decode(restored.snapshot.workspaceJson).notes.single
            .toJson(),
        _note.toJson(),
      );
      expect(
        WorkspaceData.decode(restored.snapshot.workspaceJson).noteTrash,
        isEmpty,
      );

      tester
          .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
          .clearSnackBars();
      await tester.pumpAndSettle();
      await workspace.openNote();
      await _move(tester);
      final second = await workspace.store.read();
      final secondArchive = WorkspaceData.decode(second.snapshot.workspaceJson)
          .noteTrash
          .single;
      expect(secondArchive.id, isNot(firstArchive.id));
      oldUndo();
      await tester.pumpAndSettle();
      expect(
        (await workspace.store.read()).snapshot.workspaceJson,
        second.snapshot.workspaceJson,
      );
      expect((await workspace.store.read()).revision, second.revision);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a stale workspace cannot archive or remove a newer note', (
    tester,
  ) async {
    final workspace = await _WorkspaceFixture.open(tester);
    await workspace.openNote();
    final other = await openPreferenceWorkspaceStore(
      preferences: SharedPreferencesAsync(),
      readLegacy: () async => throw StateError('The workspace already exists.'),
      key: _key,
    );
    final before = await other.read();
    final updated = _note.withContent(
      title: _title,
      body: 'Written in another window.',
    );
    final newer = await other.save(
      WorkspaceMutation.workspace(
        WorkspaceData.decode(before.snapshot.workspaceJson)
            .copyWith(notes: [updated])
            .encode(),
      ),
      expectedRevision: before.revision,
    );

    await _move(tester);
    expect(
      find.text(
        'This workspace changed in another window. Reload to try again.',
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Close details').hitTestable(), findsOneWidget);
    expect(
      (await other.read()).snapshot.workspaceJson,
      newer.snapshot.workspaceJson,
    );
    expect(
      WorkspaceData.decode(newer.snapshot.workspaceJson).noteTrash,
      isEmpty,
    );
    await other.close();

    await workspace.restart();
    await workspace.openNote();
    await _move(tester);
    final retained = WorkspaceData.decode(
      (await workspace.store.read()).snapshot.workspaceJson,
    );
    expect(retained.noteTrash.single.note.toJson(), updated.toJson());
    expect(retained.notes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'mobile recovery restores a copy when the original ID is occupied',
    (tester) async {
      final existing = _note.withContent(
        title: 'Newer note',
        body: 'Keep this body.',
      );
      final original = WorkspaceData(events: [], tasks: [], notes: [existing]);
      final workspace = await _WorkspaceFixture.open(
        tester,
        size: const Size(320, 568),
        seed: original.withNoteTrash(
          active: [existing],
          deleted: [
            NoteTrashEntry.capture(_note, at: DateTime.utc(2026, 11, 29)),
          ],
        ),
      );
      await _openTrash(tester);
      await tester.tap(find.text('Restore as copy').hitTestable());
      await tester.pumpAndSettle();

      final data = WorkspaceData.decode(
        (await workspace.store.read()).snapshot.workspaceJson,
      );
      expect(data.noteTrash, isEmpty);
      expect(
        data.notes.singleWhere((note) => note.id == existing.id).toJson(),
        existing.toJson(),
      );
      final copy = data.notes.singleWhere((note) => note.id != existing.id);
      expect(copy.toJson(), {..._note.toJson(), 'id': copy.id});
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _openTrash(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Note recovery').hitTestable());
  await tester.pumpAndSettle();
  await tester.tap(find.text('Recently Deleted').hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _snackAction(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(SnackBarAction, label).hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _move(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Note options'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Move to Recently Deleted').hitTestable());
  await tester.pumpAndSettle();
  await tester.tap(
    find.widgetWithText(FilledButton, 'Move to Recently Deleted'),
  );
  await tester.pumpAndSettle();
}

final class _WorkspaceFixture {
  _WorkspaceFixture(this.tester, this.seed);

  final WidgetTester tester;
  final WorkspaceData seed;
  final preferences = _RejectingPreferences();
  late WorkspaceStore store;
  late final EasyApp app = EasyApp(
    openStore: ({required preferences, required readLegacy}) async =>
        store = await openPreferenceWorkspaceStore(
          preferences: preferences,
          key: _key,
          readLegacy: () async => WorkspaceSnapshot(
            workspaceJson: seed.encode(),
            gymSessionJson: [],
            workoutPlanJson: [],
          ),
        ),
  );

  static Future<_WorkspaceFixture> open(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    WorkspaceData? seed,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = _WorkspaceFixture(
      tester,
      seed ?? WorkspaceData(events: [], tasks: [], notes: [_note]),
    );
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance = fixture.preferences;
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    await fixture.restart();
    return fixture;
  }

  Future<void> restart() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    if (tester.view.physicalSize.width < 720) {
      await tester.tap(find.byTooltip('Navigate').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Notes').hitTestable());
    } else {
      await tester.tap(find.bySemanticsLabel('Notes').hitTestable());
    }
    await tester.pumpAndSettle();
  }

  Future<void> openNote() async {
    await tester.tap(find.text(_title).hitTestable());
    await tester.pumpAndSettle();
  }
}

final class _RejectingPreferences extends InMemorySharedPreferencesAsync {
  _RejectingPreferences() : super.empty();

  bool rejectNextWrite = false;

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async {
    if (key == _key && rejectNextWrite) {
      rejectNextWrite = false;
      throw StateError('Synthetic note archive write failure');
    }
    return super.setString(key, value, options);
  }
}
