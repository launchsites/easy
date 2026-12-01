import 'package:easy/calendar_sources/ics_calendar.dart';
import 'package:easy/calendar_sources/internal_workspace_feed.dart';
import 'package:easy/capture/capture_review_sheet.dart';
import 'package:easy/main.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/tasks/task_workspace_feed.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _key = 'easy.test.calendar-capture-review';
const _repeat = 'Event in Work: Boxing every Tuesday 19:00 @America/New_York';
const _single = 'Event: 2026-11-05 19:00–20:00 Check-in @UTC';
const _task = 'Task: Send the brief';
const _weeklyTask = 'Task in Personal: Call Grandma every Thursday';
final _sheet = find.byType(CaptureReviewSheet);

void main() {
  testWidgets('a shared capture saves the exact reviewed task deadline', (
    tester,
  ) async {
    const text = "Task in Work: Web Design Tomorrow, 10 o'clock; $_single";
    final store = await _open(tester, text);
    final before = await store.read();
    final source = WorkspaceData.decode(before.snapshot.workspaceJson)
        .captures
        .single;
    final local = source.capturedAt.toLocal();
    final expected = DateTime(local.year, local.month, local.day + 1, 10);
    expect(find.textContaining('10:00'), findsOneWidget);
    final task = find.widgetWithText(CheckboxListTile, 'Web Design');
    expect(tester.widget<CheckboxListTile>(task).value, isTrue);
    await _tap(tester, find.widgetWithText(CheckboxListTile, 'Check-in'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Add 2 items'));
    expect(_sheet, findsNothing);
    final saved = await store.read();
    expect(saved.revision, before.revision + 1);
    final data = WorkspaceData.decode(saved.snapshot.workspaceJson);
    final record = data.tasks.single;
    expect(record.title, 'Web Design');
    expect(record.category, 'work');
    expect(record.dueAt, expected.toUtc());
    expect(record.date, DateTime(expected.year, expected.month, expected.day));
    expect(data.events.single.title, 'Check-in');
    expect(data.captures.single.text, text);
    expect(data.captures.single.applied, isTrue);
    expect(tester.takeException(), isNull);
    await store.close();
  });

  testWidgets(
    'a mixed review creates explicitly selected task and event series in one transaction',
    (tester) async {
      final store = await _open(
        tester,
        '$_task; $_repeat; $_single; $_weeklyTask',
      );
      final before = await store.read();
      final staged = WorkspaceData.decode(before.snapshot.workspaceJson);
      expect(staged.events, isEmpty);
      expect(staged.tasks, isEmpty);
      expect(staged.captures.single.applied, isFalse);
      expect(readTaskSeries(staged.sections[recurringTasksSection]), isEmpty);

      final repeat = find.widgetWithText(CheckboxListTile, 'Boxing');
      final named = find.widgetWithText(CheckboxListTile, 'Check-in');
      final task = find.widgetWithText(CheckboxListTile, 'Send the brief');
      final weeklyTask = find.widgetWithText(CheckboxListTile, 'Call Grandma');
      expect(tester.widget<CheckboxListTile>(task).value, isTrue);
      expect(tester.widget<CheckboxListTile>(repeat).value, isFalse);
      expect(tester.widget<CheckboxListTile>(named).value, isFalse);
      expect(tester.widget<CheckboxListTile>(weeklyTask).value, isFalse);
      expect(find.textContaining('Every Tuesday'), findsOneWidget);
      expect(find.textContaining(' · America/New_York'), findsOneWidget);
      expect(find.textContaining(' · UTC'), findsOneWidget);
      expect(find.textContaining('Every Thursday · First'), findsOneWidget);

      await _tap(tester, repeat);
      await _tap(tester, named);
      await _tap(tester, weeklyTask);
      await _tap(tester, find.widgetWithText(FilledButton, 'Add 4 items'));
      expect(_sheet, findsNothing);
      final saved = await store.read();
      expect(saved.revision, before.revision + 1);
      final data = WorkspaceData.decode(saved.snapshot.workspaceJson);
      final tasks = readTaskSeries(data.sections[recurringTasksSection]);
      final stored = data.tasks.singleWhere(
        (task) => task.title == 'Call Grandma',
      );
      final weekly = tasks.single;
      expect(weekly.id, stored.id);
      expect(stored.category, 'personal');
      expect(stored.date!.weekday, DateTime.thursday);
      final first = DateTime.utc(
        stored.date!.year,
        stored.date!.month,
        stored.date!.day,
      );
      final upcoming = weekly.occurrences(
        windowStart: first,
        windowEnd: first.add(const Duration(days: 14)),
      );
      expect(upcoming.map((row) => row.identityDate), [
        first,
        first.add(const Duration(days: 7)),
      ]);
      expect(upcoming.map((row) => row.task.title), [
        'Call Grandma',
        'Call Grandma',
      ]);
      expect(upcoming.first.rule.weekdays, [DateTime.thursday]);
      expect(
        TaskWorkspaceFeed(tasks).standalone(data.tasks).single.title,
        'Send the brief',
      );
      expect(data.captures.single.applied, isTrue);
      final trail = readInternalSeries(
        data.sections[workspaceCalendarSeriesSection],
      );
      final master = trail.single;
      expect(
        master.id,
        data.events.singleWhere((event) => event.title == 'Boxing').id,
      );
      expect(master.event.start.kind, IcsDateTimeKind.zoned);
      expect(master.event.start.timeZoneId, 'America/New_York');
      expect(master.event.start.components.hour, 19);
      expect(master.event.category, 'work');
      expect(master.rule.weekdays, [DateTime.tuesday]);
      final checkIn = data.events.singleWhere(
        (event) => event.title == 'Check-in',
      );
      expect(checkIn.start.toUtc(), DateTime.utc(2026, 11, 5, 19));
      expect(checkIn.end.toUtc(), DateTime.utc(2026, 11, 5, 20));
      await store.close();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a stale reviewed batch cannot create a repeating task or calendar event',
    (tester) async {
      final store = await _open(tester, '$_weeklyTask; $_repeat');
      await _tap(tester, find.widgetWithText(CheckboxListTile, 'Call Grandma'));
      await _tap(tester, find.widgetWithText(CheckboxListTile, 'Boxing'));
      final concurrent = await store.save(
        WorkspaceMutation.addRecord(WorkspaceRecordCollection.tasks, {
          'id': 'another-window',
          'title': 'Independent edit',
          'category': 'personal',
          'done': false,
        }),
      );
      await _tap(tester, find.widgetWithText(FilledButton, 'Add 2 items'));
      expect(_sheet, findsOneWidget);
      expect(find.textContaining('could not be saved'), findsOneWidget);
      final after = await store.read();
      expect(after.revision, concurrent.revision);
      expect(after.snapshot.workspaceJson, concurrent.snapshot.workspaceJson);
      final data = WorkspaceData.decode(after.snapshot.workspaceJson);
      expect(data.tasks.single.id, 'another-window');
      expect(data.events, isEmpty);
      expect(readTaskSeries(data.sections[recurringTasksSection]), isEmpty);
      expect(
        readInternalSeries(data.sections[workspaceCalendarSeriesSection]),
        isEmpty,
      );
      expect(data.captures.single.applied, isFalse);
      await store.close();
    },
  );
}

Future<WorkspaceStore> _open(WidgetTester tester, String text) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final previous = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  final observer = await openPreferenceWorkspaceStore(
    preferences: SharedPreferencesAsync(),
    key: _key,
    readLegacy: () async => WorkspaceSnapshot(
      workspaceJson: WorkspaceData(events: [], tasks: [], notes: []).encode(),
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
            key: _key,
          ),
    ),
  );
  await tester.pumpAndSettle();
  await _tap(tester, find.byTooltip('Add item'));
  await _tap(tester, find.byTooltip('Open capture review'));
  await tester.enterText(
    find.descendant(of: _sheet, matching: find.byType(TextField)),
    text,
  );
  await _tap(tester, find.widgetWithText(FilledButton, 'Review'));
  return observer;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}
