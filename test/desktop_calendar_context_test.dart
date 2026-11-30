import 'package:easy/calendar_page.dart';
import 'package:easy/list_pages.dart';
import 'package:easy/main.dart';
import 'package:easy/quick_capture.dart';
import 'package:easy/record_editor.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

final _calendar = find.byType(CalendarPage);
final _week = find.byKey(const PageStorageKey('calendar-week-schedule'));
final _addDayTask = find.byTooltip('Add task for this day');
final _calendarRailButton = find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.label == 'Calendar',
);

void main() {
  testWidgets(
    'Day plan scopes tasks, completes independently, and adds for the selected day',
    (tester) async {
      final today = DateUtils.dateOnly(DateTime.now());
      final day = _anotherDayInWeek(today);
      final dueAt = day.toUtc();
      final store = await _openCalendar(
        tester,
        size: const Size(1440, 900),
        tasks: [
          TaskItem(
            id: 'today',
            title: 'Today task',
            category: 'work',
            date: today,
          ),
          TaskItem(
            id: 'selected-timed',
            title: 'Timed task for selected day',
            category: 'work',
            date: today,
            dueAt: dueAt,
          ),
          TaskItem(
            id: 'selected-open',
            title: 'Open task for selected day',
            category: 'work',
            date: day,
          ),
          TaskItem(
            id: 'selected-done',
            title: 'Completed task for selected day',
            category: 'work',
            date: day,
            done: true,
          ),
          const TaskItem(
            id: 'undated',
            title: 'Undated task',
            category: 'work',
          ),
        ],
      );

      expect(_addDayTask.hitTestable(), findsOneWidget);
      expect(_dayTask(today, 'today'), findsOneWidget);
      expect(_dayTask(today, 'selected-timed'), findsNothing);
      await _chooseDay(tester, day);
      expect(_dayTask(day, 'today'), findsNothing);
      expect(_dayTask(day, 'selected-timed'), findsOneWidget);
      expect(_dayTask(day, 'selected-open'), findsOneWidget);
      expect(_dayTask(day, 'selected-done'), findsNothing);
      expect(_dayTask(day, 'undated'), findsNothing);

      final before = await store.read();
      final checkbox = find.descendant(
        of: _dayTask(day, 'selected-timed'),
        matching: find.byType(Checkbox),
      );
      expect(tester.widget<Checkbox>(checkbox).value, isFalse);
      await tester.tap(checkbox);
      await tester.pumpAndSettle();

      expect(_week.hitTestable(), findsOneWidget);
      expect(find.byType(TasksPage), findsNothing);
      expect(_dayTask(day, 'selected-timed'), findsNothing);
      expect(_dayTask(day, 'selected-open'), findsOneWidget);
      final completed = await store.read();
      expect(completed.revision, before.revision + 1);
      final savedTasks = WorkspaceData.decode(completed.snapshot.workspaceJson)
          .tasks;
      expect(
        savedTasks.where((task) => task.done).map((task) => task.id),
        unorderedEquals(['selected-timed', 'selected-done']),
      );

      final openTask = find.descendant(
        of: _dayTask(day, 'selected-open'),
        matching: find.byType(InkWell),
      );
      await tester.tap(openTask);
      await tester.pumpAndSettle();
      expect(find.byType(TasksPage).hitTestable(), findsOneWidget);
      expect(find.byTooltip('Close details'), findsOneWidget);
      expect((await store.read()).revision, completed.revision);
      await tester.tap(find.byTooltip('Close details'));
      await tester.pumpAndSettle();
      expect(tester.widget<CalendarPage>(_calendar).date, day);

      await tester.tap(_addDayTask);
      await tester.pumpAndSettle();
      final capture = find.byType(QuickCapture);
      final draft = tester.widget<QuickCapture>(capture);
      expect(draft.kind, RecordKind.task);
      expect(draft.date, day);
      expect(draft.initialTaskDate, day);
      expect((await store.read()).revision, completed.revision);

      await tester.enterText(
        find.descendant(of: capture, matching: find.byType(EditableText)),
        'Packing list',
      );
      await tester.tap(
        find.descendant(of: capture, matching: find.byTooltip('Add task')),
      );
      await tester.pumpAndSettle();
      expect(capture, findsNothing);
      final after = await store.read();
      expect(after.revision, completed.revision + 1);
      final added = WorkspaceData.decode(after.snapshot.workspaceJson).tasks
          .singleWhere((task) => task.title == 'Packing list');
      expect(added.date, day);
      expect(_dayTask(day, added.id), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Week and scroll position survive both desktop rail breakpoints',
    (tester) async {
      await _openCalendar(tester, size: const Size(1039, 640));
      final selected = _anotherDayInWeek(
        tester.widget<CalendarPage>(_calendar).date,
      );
      await _chooseDay(tester, selected);

      final scrollable = find.descendant(
        of: _week,
        matching: find.byType(Scrollable),
      );
      final scroll = tester.state<ScrollableState>(scrollable);
      final compactRailWidth = tester.getSize(_calendarRailButton).width;
      const offset = 110.0;
      expect(scroll.position.maxScrollExtent, greaterThan(offset));
      scroll.position.jumpTo(offset);
      await tester.pumpAndSettle();

      for (final width in [
        1039.0,
        1040.0,
        1359.0,
        1360.0,
        1359.0,
        1040.0,
        1039.0,
      ]) {
        tester.view.physicalSize = Size(width, 640);
        await tester.pumpAndSettle();
        expect(_week.hitTestable(), findsOneWidget, reason: '$width px');
        expect(tester.widget<CalendarPage>(_calendar).date, selected);
        expect(tester.state<ScrollableState>(scrollable), same(scroll));
        expect(scroll.position.pixels, closeTo(offset, .01));
        expect(
          tester.getSize(_calendarRailButton).width,
          width < 1040 ? compactRailWidth : greaterThan(compactRailWidth),
        );
        expect(_addDayTask, width >= 1360 ? findsOneWidget : findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );
}

DateTime _anotherDayInWeek(DateTime day) => DateUtils.addDaysToDate(
  day,
  day.weekday == DateTime.monday ? 1 : 1 - day.weekday,
);

Finder _dayTask(DateTime day, String id) => find.descendant(
  of: find.byKey(ValueKey(day)),
  matching: find.byKey(ValueKey(id)),
);

Future<void> _chooseDay(WidgetTester tester, DateTime day) async {
  final localizations = MaterialLocalizations.of(tester.element(_calendar));
  final date = find.descendant(
    of: _week,
    matching: find.text(localizations.formatMediumDate(day)),
  );
  await tester.tap(date);
  await tester.pumpAndSettle();
  expect(tester.widget<CalendarPage>(_calendar).date, day);
}

Future<WorkspaceStore> _openCalendar(
  WidgetTester tester, {
  required Size size,
  List<TaskItem> tasks = const [],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final platform = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
  final fixture = WorkspaceData(events: [], tasks: tasks, notes: []);
  late WorkspaceStore store;
  await tester.pumpWidget(
    EasyApp(
      openStore: ({required preferences, required readLegacy}) async {
        store = await openPreferenceWorkspaceStore(
          preferences: preferences,
          readLegacy: () async => WorkspaceSnapshot(
            workspaceJson: fixture.encode(),
            gymSessionJson: const [],
            workoutPlanJson: const [],
          ),
        );
        return store;
      },
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(_calendarRailButton);
  await tester.pumpAndSettle();
  expect(_week.hitTestable(), findsOneWidget);
  return store;
}
