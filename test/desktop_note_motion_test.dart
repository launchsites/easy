import 'package:easy/list_pages.dart';
import 'package:easy/main.dart';
import 'package:easy/notes/desktop_note_editor.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

final _list = find.byType(NotesPage);
final _editor = find.byType(DesktopNoteEditor);
final _reveal = find.byKey(const ValueKey('desktop-note-reveal'));
final _listReveal = find.byKey(const ValueKey('desktop-note-list-reveal'));
final _search = find.descendant(of: _list, matching: find.byType(TextField));

void main() {
  testWidgets('Notes keeps its panes still while their content fades', (
    tester,
  ) async {
    await _openNotes(tester);
    final closedList = tester.getRect(_list);
    final listState = tester.state<State<NotesPage>>(_list);
    await tester.tap(find.byTooltip('Search notes'));
    await tester.pumpAndSettle();
    await tester.enterText(_search, 'log');
    await tester.pumpAndSettle();

    await tester.tap(_row('Project log'));
    await tester.pump();
    final openList = tester.getRect(_list);
    final editorRect = tester.getRect(_editor);
    expect(openList.right, closedList.right);
    expect(openList.left, greaterThan(closedList.left));
    expect(editorRect.right, lessThan(openList.left));
    expect(_opacity(tester), lessThan(1));

    await tester.pump(const Duration(milliseconds: 45));
    expect(tester.getRect(_list), openList);
    expect(tester.getRect(_editor), editorRect);
    expect(_opacity(tester), inExclusiveRange(0, 1));
    await tester.pump(const Duration(milliseconds: 75));
    expect(_opacity(tester), inExclusiveRange(0, 1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_opacity(tester), 1);
    final editorState = tester.state<State<DesktopNoteEditor>>(_editor);

    await tester.tap(_row('Travel log'));
    await tester.pump();
    expect(tester.widget<DesktopNoteEditor>(_editor).note.id, 'travel');
    expect(tester.state<State<DesktopNoteEditor>>(_editor), same(editorState));
    expect(tester.getRect(_list), openList);
    expect(_opacity(tester), 1);

    await tester.tap(find.byTooltip('Close details'));
    await tester.pump();
    expect(_editor, findsNothing);
    expect(tester.getRect(_list), closedList);
    expect(tester.state<State<NotesPage>>(_list), same(listState));
    expect(tester.widget<TextField>(_search).controller!.text, 'log');
    expect(_opacity(tester, _listReveal), inExclusiveRange(0, 1));
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.getRect(_list), closedList);
    expect(_opacity(tester, _listReveal), inExclusiveRange(0, 1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_opacity(tester, _listReveal), 1);

    await tester.tap(_row('Project log'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(750, 900);
    await tester.pump();
    expect(_list, findsNothing);
    expect(
      tester.state<State<NotesPage>>(
        find.byType(NotesPage, skipOffstage: false),
      ),
      same(listState),
    );
    expect(_editor.hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Close details'));
    await tester.pump();
    expect(_list.hitTestable(), findsOneWidget);
    expect(tester.widget<TextField>(_search).controller!.text, 'log');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Reduced motion opens Notes fully visible on its first frame', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _openNotes(tester);
    final closedList = tester.getRect(_list);
    await tester.tap(_row('Project log'));
    await tester.pump();
    expect(MediaQuery.reduceMotionOf(tester.element(_editor)), isTrue);
    expect(_opacity(tester), 1);
    final openList = tester.getRect(_list);
    expect(openList.right, closedList.right);
    expect(openList.left, greaterThan(closedList.left));
    await tester.pump(const Duration(milliseconds: 45));
    expect(tester.getRect(_list), openList);
    expect(_opacity(tester), 1);
    await tester.tap(find.byTooltip('Close details'));
    await tester.pump();
    expect(_opacity(tester, _listReveal), 1);
  });
}

Finder _row(String label) =>
    find.descendant(of: _list, matching: find.text(label));

double _opacity(WidgetTester tester, [Finder? target]) =>
    tester.widget<FadeTransition>(target ?? _reveal).opacity.value;

Future<void> _openNotes(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final previous = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  final workspace = WorkspaceData(
    events: [],
    tasks: [],
    notes: [
      NoteItem(
        id: 'project',
        title: 'Project log',
        body: 'Outline next steps',
        updated: DateTime.utc(2026, 11, 30),
      ),
      NoteItem(
        id: 'travel',
        title: 'Travel log',
        body: 'Pack a charger',
        updated: DateTime.utc(2026, 11, 29),
      ),
    ],
  );
  await tester.pumpWidget(
    EasyApp(
      openStore: ({required preferences, required readLegacy}) =>
          openPreferenceWorkspaceStore(
            preferences: preferences,
            readLegacy: () async => WorkspaceSnapshot(
              workspaceJson: workspace.encode(),
              gymSessionJson: const [],
              workoutPlanJson: const [],
            ),
          ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Notes'));
  await tester.pumpAndSettle();
}
