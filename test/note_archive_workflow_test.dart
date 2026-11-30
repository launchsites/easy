import 'package:easy/list_pages.dart';
import 'package:easy/main.dart';
import 'package:easy/notes/desktop_note_editor.dart';
import 'package:easy/notes/note_recovery_dialog.dart';
import 'package:easy/search/workspace_search_dialog.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/sync/src/workspace_sync_record.dart';
import 'package:easy/sync/workspace_sync.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _key = 'easy.test.note-archive';
const _title = 'Private workshop note';
const _task = TaskItem(
  id: 'linked-archive-task',
  title: 'Check the workshop',
  category: 'work',
);
final _original = NoteItem(
  id: 'archive-workshop',
  title: _title,
  body: 'Searchable snowdrop detail.',
  updated: DateTime.utc(2026, 11, 27),
  category: 'work',
  pinned: true,
  folder: 'Workshop',
  tags: const ['Materials'],
  links: const [NoteLink(kind: NoteLinkKind.task, id: 'linked-archive-task')],
);

void main() {
  test(
    'archive metadata survives ordinary edits, note backup and reviewed sync',
    () {
      final at = DateTime.utc(2026, 11, 30, 8, 30);
      final archived = _original
          .withArchive(at)
          .withContent(title: _title, body: _original.body);
      expect(archived.toJson()['archivedAt'], at.toIso8601String());
      expect(NoteItem.fromJson(archived.toJson()).archivedAt, at);
      expect(archived.withId('copy-id').archivedAt, at);
      expect(_original.toJson(), isNot(contains('archivedAt')));
      final projected = WorkspaceSyncRecord.fromSaved(
        SyncRecordKind.note,
        archived.toJson(),
      );
      final incoming = WorkspaceSyncRecord.fromJournalVersion(
        projected.key,
        projected.document,
      );
      expect(NoteItem.fromJson(incoming.document).archivedAt, at);
      expect(archived.withArchive(null).toJson(), _original.toJson());
    },
  );

  testWidgets(
    'Archive hides the live note but keeps its backlink and survives restart',
    (tester) async {
      final fixture = await _Fixture.open(tester);
      await fixture.openNote();
      await fixture.choose('Archive note');
      expect(find.text('Archive note?'), findsOneWidget);
      await fixture.press('Cancel');
      expect((await fixture.data()).notes.single.archived, isFalse);

      await fixture.archive();
      expect(fixture.noteRow, findsNothing);
      final archived = await fixture.data();
      expect(archived.noteTrash, isEmpty);
      expect(archived.notes.single.archived, isTrue);
      expect(archived.notes.single.id, _original.id);
      expect(archived.notes.single.links, _original.links);
      expect(archived.notes.single.body, _original.body);

      await tester.tap(find.text('Search workspace').first);
      await tester.pumpAndSettle();
      final globalSearch = find.descendant(
        of: find.byType(WorkspaceSearchDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(globalSearch, 'snowdrop');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.text('No matching records.'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await fixture.restart();
      expect(fixture.noteRow, findsNothing);
      await fixture.press('Tasks');
      await fixture.press(_task.title);
      await tester.tap(find.widgetWithText(ListTile, _title).hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(DesktopNoteEditor), findsOneWidget);
      expect(find.text('Archived'), findsOneWidget);
      await tester.tap(find.byTooltip('Close details').hitTestable());
      await tester.pumpAndSettle();
      await fixture.press('Notes');
      await fixture.recoveryTab('Archive');

      final scopedSearch = find.descendant(
        of: find.byType(NoteRecoveryDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(scopedSearch, 'nonexistent');
      await tester.pumpAndSettle();
      expect(find.text('No matching archived notes.'), findsOneWidget);
      await tester.enterText(scopedSearch, 'snowdrop');
      await tester.pumpAndSettle();
      expect(fixture.recoveryText(_title).hitTestable(), findsOneWidget);
      await tester.tap(fixture.recoveryText('Unarchive').hitTestable());
      await tester.pumpAndSettle();
      expect((await fixture.data()).notes.single.toJson(), _original.toJson());
      await tester.tap(find.byTooltip('Close note recovery').hitTestable());
      await tester.pumpAndSettle();
      expect(fixture.noteRow.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Trash restoration preserves Archive and unarchiving can be retried',
    (tester) async {
      final fixture = await _Fixture.open(tester);
      await fixture.openNote();
      await fixture.archive();
      await fixture.recoveryTab('Archive');
      await tester.tap(fixture.recoveryText('Open note').hitTestable());
      await tester.pumpAndSettle();
      await fixture.choose('Move to Recently Deleted');
      await tester.tap(
        find
            .widgetWithText(FilledButton, 'Move to Recently Deleted')
            .hitTestable(),
      );
      await tester.pumpAndSettle();
      final deleted = await fixture.data();
      expect(deleted.notes, isEmpty);
      expect(deleted.noteTrash.single.note.archived, isTrue);

      await fixture.recoveryTab('Recently Deleted');
      await tester.tap(fixture.recoveryText('Restore').hitTestable());
      await tester.pumpAndSettle();
      final restored = await fixture.data();
      expect(restored.noteTrash, isEmpty);
      expect(restored.notes.single.archived, isTrue);
      await tester.tap(fixture.recoveryText('Archive').hitTestable());
      await tester.pumpAndSettle();
      fixture.platform.rejectNextWrite = true;
      await tester.tap(fixture.recoveryText('Unarchive').hitTestable());
      await tester.pumpAndSettle();
      expect((await fixture.data()).notes.single.archived, isTrue);
      expect(
        fixture.recoveryText('The note could not be unarchived.'),
        findsOneWidget,
      );
      await tester.tap(fixture.recoveryText('Unarchive').hitTestable());
      await tester.pumpAndSettle();
      expect((await fixture.data()).notes.single.toJson(), _original.toJson());
      expect(tester.takeException(), isNull);
    },
  );
}

final class _Fixture {
  _Fixture(this.tester);

  final WidgetTester tester;
  final platform = _RejectingPreferences();
  late final WorkspaceStore observer;
  late final app = EasyApp(
    openStore: ({required preferences, required readLegacy}) =>
        openPreferenceWorkspaceStore(
          preferences: preferences,
          readLegacy: readLegacy,
          key: _key,
        ),
  );

  static Future<_Fixture> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final fixture = _Fixture(tester);
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance = fixture.platform;
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    fixture.observer = await openPreferenceWorkspaceStore(
      preferences: SharedPreferencesAsync(),
      key: _key,
      readLegacy: () async => WorkspaceSnapshot(
        workspaceJson: WorkspaceData(
          events: [],
          tasks: [_task],
          notes: [_original],
        ).encode(),
        gymSessionJson: [],
        workoutPlanJson: [],
      ),
    );
    await fixture.restart();
    return fixture;
  }

  Future<void> restart() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await press('Notes');
  }

  Future<WorkspaceData> data() async =>
      WorkspaceData.decode((await observer.read()).snapshot.workspaceJson);

  Finder get noteRow =>
      find.descendant(of: find.byType(NotesPage), matching: find.text(_title));
  Finder recoveryText(String text) => find.descendant(
    of: find.byType(NoteRecoveryDialog),
    matching: find.text(text),
  );

  Future<void> press(String label) async {
    await tester.tap(find.text(label).hitTestable().first);
    await tester.pumpAndSettle();
  }

  Future<void> openNote() async {
    await tester.tap(noteRow.hitTestable());
    await tester.pumpAndSettle();
  }

  Future<void> choose(String label) async {
    await tester.tap(find.byTooltip('Note options').hitTestable());
    await tester.pumpAndSettle();
    await press(label);
  }

  Future<void> archive() async {
    await choose('Archive note');
    await tester.tap(
      find.widgetWithText(FilledButton, 'Archive note').hitTestable(),
    );
    await tester.pumpAndSettle();
  }

  Future<void> recoveryTab(String tab) async {
    await tester.tap(find.byTooltip('Note recovery').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(recoveryText(tab).hitTestable());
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
      throw StateError('Synthetic archive write failure');
    }
    return super.setString(key, value, options);
  }
}
