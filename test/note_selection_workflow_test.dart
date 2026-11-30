import 'package:easy/list_pages.dart';
import 'package:easy/main.dart';
import 'package:easy/notes/desktop_note_editor.dart';
import 'package:easy/quick_capture.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _storageKey = 'easy.test.note-selection';
const _noteTitle = 'Project source note';
const _noteId = 'selection-source';

void main() {
  testWidgets(
    'reviewed desktop task and note link commit together after retry',
    (tester) async {
      const passage = 'Send the revised brief tomorrow';
      const sourceText = 'More notes and context.\n\n$passage';
      final fixture = await _Fixture.open(tester, sourceText: sourceText);
      final editor = find.byType(DesktopNoteEditor);
      final body = find
          .descendant(of: editor, matching: find.byType(TextField))
          .last;
      final controller = tester.widget<TextField>(body).controller!;
      await tester.tap(body);
      controller.selection = const TextSelection(
        baseOffset: sourceText.length - passage.length,
        extentOffset: sourceText.length,
      );
      await tester.pumpAndSettle();
      final selection = find.byTooltip('Create from selection').hitTestable();
      expect(selection, findsOneWidget);
      await tester.tap(selection);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Draft task').hitTestable());
      await tester.pumpAndSettle();
      final capture = find.byType(QuickCapture);
      expect(capture, findsOneWidget);
      expect(tester.widget<QuickCapture>(capture).allowReview, isFalse);
      expect(tester.widget<QuickCapture>(capture).allowVoice, isFalse);
      expect(
        find.descendant(
          of: capture,
          matching: find.widgetWithText(TextButton, 'Event'),
        ),
        findsNothing,
      );
      final input = find.descendant(
        of: capture,
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(input).controller!.text, passage);
      expect((await fixture.data()).tasks, isEmpty);
      expect((await fixture.data()).notes.single.links, isEmpty);

      fixture.platform.rejectNextWrite = true;
      await tester.tap(find.byTooltip('Add task').hitTestable());
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The linked draft could not be saved'),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(input).controller!.text, passage);
      expect((await fixture.data()).tasks, isEmpty);
      expect((await fixture.data()).notes.single.links, isEmpty);
      await tester.tap(find.byTooltip('Retry saving capture').hitTestable());
      await tester.pumpAndSettle();
      expect(capture, findsNothing);

      final stored = await fixture.data();
      final task = stored.tasks.single;
      expect(task.title, 'Send the revised brief');
      expect(task.category, 'work');
      final source = stored.notes.single;
      expect(source.id, _noteId);
      expect(source.body, sourceText);
      expect(source.links.single.kind, NoteLinkKind.task);
      expect(source.links.single.id, task.id);

      await tester.tap(find.byTooltip('Preview Markdown').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, task.title).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Linked notes').hitTestable(), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, _noteTitle).hitTestable());
      await tester.pumpAndSettle();
      expect(editor, findsOneWidget);
      expect(tester.widget<TextField>(body).controller!.text, sourceText);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('phone selected Markdown text opens a reviewed calendar draft', (
    tester,
  ) async {
    const passage = 'Run-through tomorrow, 10–11am';
    final fixture = await _Fixture.open(
      tester,
      sourceText: passage,
      size: const Size(390, 844),
    );
    final selection = tester.state<SelectableRegionState>(
      find.byType(SelectableRegion),
    );
    selection.selectAll();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Create from selection').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draft event').hitTestable());
    await tester.pumpAndSettle();
    final capture = find.byType(QuickCapture);
    expect(capture, findsOneWidget);
    final input = find.descendant(
      of: capture,
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(input).controller!.text, passage);
    expect((await fixture.data()).events, isEmpty);
    await tester.tap(find.byTooltip('Add event').hitTestable());
    await tester.pumpAndSettle();
    expect(capture, findsNothing);
    final data = await fixture.data();
    final event = data.events.single;
    expect(event.title, 'Run-through');
    expect(event.start.hour, 10);
    expect(event.end.hour, 11);
    expect(event.category, 'work');
    final link = data.notes.single.links.single;
    expect(link.kind, NoteLinkKind.event);
    expect(link.id, event.id);
    expect(tester.takeException(), isNull);
  });
}

final class _Fixture {
  _Fixture(this.tester);

  final WidgetTester tester;
  final platform = _RejectingPreferences();
  late final WorkspaceStore observer;

  static Future<_Fixture> open(
    WidgetTester tester, {
    required String sourceText,
    Size size = const Size(1440, 900),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final fixture = _Fixture(tester);
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance = fixture.platform;
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    final source = NoteItem(
      id: _noteId,
      title: _noteTitle,
      body: sourceText,
      updated: DateTime.utc(2026, 11, 28),
      category: 'work',
    );
    fixture.observer = await openPreferenceWorkspaceStore(
      preferences: SharedPreferencesAsync(),
      key: _storageKey,
      readLegacy: () async => WorkspaceSnapshot(
        workspaceJson: WorkspaceData(
          events: [],
          tasks: [],
          notes: [source],
        ).encode(),
        gymSessionJson: [],
        workoutPlanJson: [],
      ),
    );
    await tester.pumpWidget(
      EasyApp(
        openStore: ({required preferences, required readLegacy}) =>
            openPreferenceWorkspaceStore(
              preferences: preferences,
              readLegacy: readLegacy,
              key: _storageKey,
            ),
      ),
    );
    await tester.pumpAndSettle();
    if (size.width < 720) {
      await tester.tap(find.byTooltip('Navigate'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Notes').hitTestable());
    } else {
      await tester.tap(find.text('Notes').first);
    }
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .descendant(
            of: find.byType(NotesPage),
            matching: find.text(_noteTitle),
          )
          .hitTestable(),
    );
    await tester.pumpAndSettle();
    return fixture;
  }

  Future<WorkspaceData> data() async =>
      WorkspaceData.decode((await observer.read()).snapshot.workspaceJson);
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
    if (key == _storageKey && rejectNextWrite) {
      rejectNextWrite = false;
      throw StateError('Synthetic workspace write failure');
    }
    return super.setString(key, value, options);
  }
}
