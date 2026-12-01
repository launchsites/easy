import 'package:easy/calendar_sources/ics_calendar.dart';
import 'package:easy/calendar_sources/internal_workspace_feed.dart';
import 'package:easy/capture/capture_review_sheet.dart';
import 'package:easy/main.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _key = 'easy.test.calendar-capture-review';
const _repeat = 'Event in Work: every Tuesday 19:00 Boxing @America/New_York';
const _single = 'Event: 2026-11-05 19:00–20:00 Check-in @UTC';
const _task = 'Task: Send the brief';
final _sheet = find.byType(CaptureReviewSheet);

void main() {
  testWidgets(
    'a mixed review adds only the explicitly selected scheduled rows in one transaction',
    (tester) async {
      final store = await _open(tester, '$_task; $_repeat; $_single');
      final before = await store.read();
      final staged = WorkspaceData.decode(before.snapshot.workspaceJson);
      expect(staged.events, isEmpty);
      expect(staged.tasks, isEmpty);
      expect(staged.captures.single.applied, isFalse);

      final repeat = find.widgetWithText(CheckboxListTile, 'Boxing');
      final named = find.widgetWithText(CheckboxListTile, 'Check-in');
      final task = find.widgetWithText(CheckboxListTile, 'Send the brief');
      expect(tester.widget<CheckboxListTile>(task).value, isTrue);
      expect(tester.widget<CheckboxListTile>(repeat).value, isFalse);
      expect(tester.widget<CheckboxListTile>(named).value, isFalse);
      expect(find.textContaining('Every Tuesday'), findsOneWidget);
      expect(find.textContaining(' · America/New_York'), findsOneWidget);
      expect(find.textContaining(' · UTC'), findsOneWidget);

      await _tap(tester, repeat);
      await _tap(tester, named);
      await _tap(tester, find.widgetWithText(FilledButton, 'Add 3 items'));
      expect(_sheet, findsNothing);
      final saved = await store.read();
      expect(saved.revision, before.revision + 1);
      final data = WorkspaceData.decode(saved.snapshot.workspaceJson);
      expect(data.tasks.single.title, 'Send the brief');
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
    'a stale reviewed calendar batch cannot create an event or series',
    (tester) async {
      final store = await _open(tester, '$_task; $_repeat');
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
