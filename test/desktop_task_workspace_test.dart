import 'package:easy/list_pages.dart';
import 'package:easy/main.dart';
import 'package:easy/quick_capture.dart';
import 'package:easy/record_editor.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  for (final width in [750.0, 1440.0]) {
    testWidgets('Tasks restores the opening row after Back at $width', (
      tester,
    ) async {
      const title = 'Keyboard project outline';
      await _openWorkspace(tester, [
        const TaskItem(id: 'outline', title: title, category: 'work'),
      ]);
      tester.view.physicalSize = Size(width, 900);
      if (width == 750) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(reduceMotion: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      }
      await tester.pump();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == 'Tasks',
        ),
      );
      await tester.pumpAndSettle();
      final row = find.descendant(
        of: find.byType(TasksPage),
        matching: find.text(title),
      );
      FocusNode rowFocus() => Focus.of(tester.element(row));
      rowFocus().requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final close = find.byTooltip('Close details');
      final backIcon = find.descendant(
        of: close,
        matching: find.byType(BackButtonIcon),
      );
      expect(Focus.of(tester.element(backIcon)).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(close, findsNothing);
      expect(rowFocus().hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(close, findsOneWidget);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(rowFocus().hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == 'Notes',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NotesPage), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        isNot('Task detail trigger'),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('desktop opens a titled task beside a usable task list', (
    tester,
  ) async {
    const selected = 'Draft a homepage brief';
    const other = 'Send a project update';
    final preferences = await _openWorkspace(tester, [
      TaskItem(
        id: 'brief',
        title: selected,
        category: 'work',
        date: dateOnly(DateTime.now()),
      ),
      TaskItem(
        id: 'update',
        title: other,
        category: 'work',
        date: dateOnly(DateTime.now()),
      ),
    ]);
    await _navigate(tester, 'Tasks');
    final list = find.byType(TasksPage);
    final selectedRow = find.descendant(
      of: list,
      matching: find.text(selected),
    );
    final otherRow = find.descendant(of: list, matching: find.text(other));
    await tester.tap(selectedRow);
    await tester.pumpAndSettle();

    expect(find.text(selected), findsNWidgets(2));
    final listTitle = selectedRow.evaluate().single;
    final heading = find.byWidget(
      find
          .text(selected)
          .evaluate()
          .singleWhere((node) => node != listTitle)
          .widget,
    );
    expect(heading.hitTestable(), findsOneWidget);
    expect(otherRow.hitTestable(), findsOneWidget);
    expect(tester.getRect(heading).right, lessThan(tester.getRect(list).left));
    expect(
      tester.getCenter(heading).dx,
      lessThan(tester.getCenter(selectedRow).dx),
    );
    expect(find.text('Search workspace'), findsOneWidget);
    expect(find.byType(RecordEditor), findsNothing);

    Finder checkbox(String title) => find.descendant(
      of: list,
      matching: find.byWidgetPredicate(
        (widget) => widget is Checkbox && widget.semanticLabel == title,
      ),
    );
    expect(tester.widget<Checkbox>(checkbox(other)).value, isFalse);
    await tester.tap(checkbox(other));
    await tester.pumpAndSettle();

    expect(find.text(selected), findsNWidgets(2));
    expect(find.text(other), findsOneWidget);
    expect(tester.widget<Checkbox>(checkbox(other)).value, isTrue);
    expect(tester.widget<Checkbox>(checkbox(selected)).value, isFalse);
    final tasks = await _savedTasks(preferences);
    expect(tasks.singleWhere((task) => task.id == 'update').done, isTrue);
    expect(tasks.singleWhere((task) => task.id == 'brief').done, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop New focuses contextual capture and saves spoken time', (
    tester,
  ) async {
    final preferences = await _openWorkspace(tester, const []);
    await _navigate(tester, 'Tasks');
    final localAnchor = DateTime.now();
    await _chord(
      tester,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.keyN,
    );
    final capture = find.byType(QuickCapture);
    final field = find.descendant(
      of: capture,
      matching: find.byType(EditableText),
    );
    expect(tester.widget<QuickCapture>(capture).kind, RecordKind.task);
    expect(
      tester.widget<EditableText>(field).focusNode.hasPrimaryFocus,
      isTrue,
    );

    await tester.enterText(field, "Web Design Tomorrow, 10 o'clock");
    await _chord(
      tester,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.enter,
    );
    expect(capture, findsNothing);
    expect(
      find.descendant(
        of: find.byType(TasksPage),
        matching: find.text('Web Design'),
      ),
      findsOneWidget,
    );
    final task = (await _savedTasks(preferences)).single;
    final localDeadline = DateTime(
      localAnchor.year,
      localAnchor.month,
      localAnchor.day + 1,
      10,
    );
    expect(task.title, 'Web Design');
    expect(task.date, dateOnly(localDeadline));
    expect(task.dueAt?.toLocal(), localDeadline);

    await _navigate(tester, 'Calendar');
    await _chord(tester, LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.keyN);
    expect(tester.widget<QuickCapture>(capture).kind, RecordKind.event);
    expect(
      tester.widget<EditableText>(field).focusNode.hasPrimaryFocus,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the narrow Tasks companion keeps details and controls usable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1120, 820);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.now();
    final parent = TaskItem(
      id: 'parent',
      title: 'Review every page of the homepage brief',
      category: 'work',
      dueAt: DateTime(now.year, now.month, now.day - 1, 12, 30),
      estimatedMinutes: 45,
      priority: TaskPriority.high,
    );
    const child = TaskItem(
      id: 'child',
      parentId: 'parent',
      title: 'Read comments',
      category: '',
    );
    const completed = TaskItem(
      id: 'done',
      title: 'Share the previous brief',
      category: '',
      done: true,
    );
    TaskItem? toggled;
    TaskItem? opened;
    await tester.pumpWidget(
      MaterialApp(
        theme: easyTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 248,
              child: TasksPage(
                companion: true,
                selectedTaskId: parent.id,
                tasks: [parent, child, completed],
                onToggle: (task) => toggled = task,
                onTaskTap: (task) => opened = task,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final page = tester.getRect(find.byType(TasksPage));
    final title = find.text(parent.title);
    for (final label in [
      title,
      find.text('Overdue'),
      find.textContaining('12:30'),
      find.text('Work'),
      find.text('High priority'),
      find.text('45 min'),
    ]) {
      expect(label, findsOneWidget);
      final rect = tester.getRect(label);
      expect(rect.left, greaterThanOrEqualTo(page.left));
      expect(rect.right, lessThanOrEqualTo(page.right));
    }
    expect(
      find.ancestor(
        of: title,
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Complete ${parent.title}'));
    expect(toggled, same(parent));
    expect(opened, isNull);
    await tester.tap(find.byTooltip('Collapse ${parent.title}'));
    await tester.pumpAndSettle();
    expect(find.text(child.title), findsNothing);
    expect(find.text('1 subtask'), findsOneWidget);
    await tester.tap(title);
    expect(opened, same(parent));

    final completedFilter = find.widgetWithText(TextButton, 'Completed');
    await tester.tap(completedFilter);
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    expect(find.text(completed.title).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<SharedPreferencesAsync> _openWorkspace(
  WidgetTester tester,
  List<TaskItem> tasks,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final previous = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  final preferences = SharedPreferencesAsync();
  await preferences.setString(
    'easy.workspace.v1',
    WorkspaceData(events: const [], tasks: tasks, notes: const []).encode(),
  );
  await tester.pumpWidget(
    const EasyApp(openStore: openPreferenceWorkspaceStore),
  );
  await tester.pumpAndSettle();
  return preferences;
}

Future<List<TaskItem>> _savedTasks(SharedPreferencesAsync preferences) async {
  final store = await openPreferenceWorkspaceStore(
    preferences: preferences,
    readLegacy: () async => throw StateError('Expected an initialized store.'),
  );
  try {
    return WorkspaceData.decode((await store.read()).snapshot.workspaceJson)
        .tasks;
  } finally {
    await store.close();
  }
}

Future<void> _navigate(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).first);
  await tester.pumpAndSettle();
}

Future<void> _chord(
  WidgetTester tester,
  LogicalKeyboardKey modifier,
  LogicalKeyboardKey key,
) async {
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(modifier);
  await tester.pumpAndSettle();
}
