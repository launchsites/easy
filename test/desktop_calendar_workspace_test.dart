import 'package:easy/calendar_page.dart';
import 'package:easy/main.dart';
import 'package:easy/quick_capture.dart';
import 'package:easy/record_editor.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/sync/src/sync_change.dart' show SyncRecordKind;
import 'package:easy/sync/src/workspace_sync_record.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  for (final (name, modifier) in [
    ('Control', LogicalKeyboardKey.controlLeft),
    ('Meta', LogicalKeyboardKey.metaLeft),
  ]) {
    testWidgets('$name+N opens event capture for the selected Calendar date', (
      tester,
    ) async {
      final (store, selectedDay) = await _openCalendar(tester);
      final before = await store.read();
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();

      final capture = find.byType(QuickCapture);
      expect(capture, findsOneWidget);
      final widget = tester.widget<QuickCapture>(capture);
      expect(widget.kind, RecordKind.event);
      expect(widget.date, selectedDay);
      final input = find.descendant(
        of: capture,
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
      expect((await store.read()).revision, before.revision);

      await tester.tap(
        find.descendant(of: capture, matching: find.byTooltip('Close')),
      );
      await tester.pumpAndSettle();
      expect(capture, findsNothing);
      expect((await store.read()).revision, before.revision);
    });
  }

  testWidgets('desktop Calendar drag opens a draft and saves only on review', (
    tester,
  ) async {
    final (store, selectedDay) = await _openCalendar(tester);
    final before = await store.read();
    final range = DateTimeRange(
      start: DateTime(
        selectedDay.year,
        selectedDay.month,
        selectedDay.day,
        9,
        15,
      ),
      end: DateTime(
        selectedDay.year,
        selectedDay.month,
        selectedDay.day,
        10,
        30,
      ),
    );
    final editor = find.byType(RecordEditor);

    Future<void> selectTime() async {
      final column = tester.getRect(
        find.byKey(ValueKey(('calendar-selection', selectedDay))),
      );
      final start = Offset(column.center.dx, column.top + 57 * 1.25);
      final end = Offset(column.center.dx, column.top + 57 * 2.5);
      final mouse = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveTo(end);
      await tester.pump();
      expect(editor, findsNothing);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(editor, findsOneWidget);
      expect(tester.widget<RecordEditor>(editor).initialEventRange, range);
      expect((await store.read()).revision, before.revision);
    }

    await selectTime();
    await tester.tap(
      find.descendant(of: editor, matching: find.byTooltip('Close')),
    );
    await tester.pumpAndSettle();
    expect(editor, findsNothing);
    expect((await store.read()).revision, before.revision);

    await selectTime();
    await tester.enterText(
      find.descendant(of: editor, matching: find.byType(TextFormField)).first,
      'Draft from the week grid',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Add event'));
    await tester.pumpAndSettle();

    expect(editor, findsNothing);
    final after = await store.read();
    expect(after.revision, before.revision + 1);
    final event = WorkspaceData.decode(after.snapshot.workspaceJson)
        .events
        .single;
    expect(event.title, 'Draft from the week grid');
    expect(event.start, range.start);
    expect(event.end, range.end);
    expect(event.allDay, isFalse);
    expect(
      tester.widget<CalendarPage>(find.byType(CalendarPage)).date,
      selectedDay,
    );
  });

  testWidgets(
    'a saved event move writes only after review and keeps record metadata',
    (tester) async {
      final event = _savedFixture();
      final (store, day) = await _openCalendar(tester, events: [event]);
      final before = await store.read();
      await _reviewSavedMove(tester, day, event);
      expect((await store.read()).revision, before.revision);
      final proposed = tester
          .widget<RecordEditor>(find.byType(RecordEditor))
          .event!;
      expect(proposed.id, event.id);
      expect(proposed.start, event.start.add(const Duration(hours: 1)));
      expect(proposed.end, event.end.add(const Duration(hours: 1)));
      expect(proposed.blocksTime, false);

      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      final saved = await store.read();
      expect(saved.revision, before.revision + 1);
      final refreshed = WorkspaceData.decode(saved.snapshot.workspaceJson)
          .events
          .single;
      expect(refreshed.id, event.id);
      expect(refreshed.start, proposed.start);
      expect(refreshed.end, proposed.end);
      expect(refreshed.description, event.description);
      expect(refreshed.location, event.location);
      expect(refreshed.blocksTime, false);
      final portable = WorkspaceSyncRecord.fromSaved(
        SyncRecordKind.calendarEvent,
        workspaceEventJson(refreshed),
      );
      final received = WorkspaceSyncRecord.fromJournalVersion(
        portable.key,
        portable.document,
      );
      expect(received.document['blocksTime'], false);
    },
  );

  testWidgets(
    'a competing timing save stays in the editor until specifically reviewed',
    (tester) async {
      final event = _savedFixture();
      final (store, day) = await _openCalendar(tester, events: [event]);
      final before = await store.read();
      await _reviewSavedMove(tester, day, event);
      final editor = find.byType(RecordEditor);
      final proposal = tester.widget<RecordEditor>(editor).event!;

      final later = event.withTiming(
        DateTimeRange(
          start: event.start.add(const Duration(hours: 3)),
          end: event.end.add(const Duration(hours: 3)),
        ),
      );
      final competing = WorkspaceData.decode(before.snapshot.workspaceJson)
          .copyWith(events: [later]);
      await store.save(
        WorkspaceMutation.workspace(competing.encode()),
        expectedRevision: before.revision,
      );

      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      final after = await store.read();
      expect(after.revision, before.revision + 1);
      expect(after.snapshot.workspaceJson, competing.encode());
      expect(editor, findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Some fields changed in another window. Your edits are still here.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Review changes').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Review event changes'), findsOneWidget);
      expect(find.text('Dates and times'), findsOneWidget);
      await tester.tap(find.text('Use my changes').hitTestable());
      await tester.pumpAndSettle();
      final accepted = await store.read();
      expect(accepted.revision, after.revision + 1);
      expect(editor, findsNothing);
      final saved = WorkspaceData.decode(accepted.snapshot.workspaceJson)
          .events
          .single;
      expect(saved.start, proposal.start);
      expect(saved.end, proposal.end);
      expect(saved.description, event.description);
    },
  );

  testWidgets(
    'an event title edit keeps independently saved precise times and metadata',
    (tester) async {
      final event = _savedFixture();
      final (store, day) = await _openCalendar(tester, events: [event]);
      final before = await store.read();
      final card = find.byKey(
        ValueKey(('calendar-saved-event', day, event.id)),
      );
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit').hitTestable());
      await tester.pumpAndSettle();
      final editor = find.byType(RecordEditor);
      expect(editor, findsOneWidget);
      await tester.enterText(
        find.descendant(of: editor, matching: find.byType(TextFormField)).first,
        'Workshop handoff',
      );
      final offset = const Duration(hours: 3, seconds: 18, microseconds: 123);
      final later = event.withTiming(
        DateTimeRange(
          start: event.start.add(offset),
          end: event.end.add(offset),
        ),
      );
      final competing = WorkspaceData.decode(before.snapshot.workspaceJson)
          .copyWith(events: [later]);
      await store.save(
        WorkspaceMutation.workspace(competing.encode()),
        expectedRevision: before.revision,
      );
      await tester.tap(find.text('Save changes').hitTestable());
      await tester.pumpAndSettle();
      expect(editor, findsNothing);
      final after = await store.read();
      expect(after.revision, before.revision + 2);
      final saved = WorkspaceData.decode(after.snapshot.workspaceJson)
          .events
          .single;
      expect(workspaceEventJson(saved), {
        ...workspaceEventJson(later),
        'title': 'Workshop handoff',
      });
    },
  );
}

DateTime _otherDayInWeek(DateTime day) => DateUtils.addDaysToDate(
  day,
  day.weekday == DateTime.monday ? 1 : 1 - day.weekday,
);

CalendarEvent _savedFixture() {
  final day = _otherDayInWeek(DateUtils.dateOnly(DateTime.now()));
  final start = DateTime(day.year, day.month, day.day, 9);
  return CalendarEvent(
    id: 'review-event',
    title: 'Keep my event',
    start: start,
    end: start.add(const Duration(hours: 1)),
    category: 'work',
    blocksTime: false,
    description: 'Existing event details',
    location: 'Desk 7',
  );
}

Future<void> _reviewSavedMove(
  WidgetTester tester,
  DateTime day,
  CalendarEvent event,
) async {
  final card = find.byKey(ValueKey(('calendar-saved-event', day, event.id)));
  await tester.ensureVisible(card);
  await tester.pumpAndSettle();
  await tester.drag(card, const Offset(0, 57), kind: PointerDeviceKind.mouse);
  await tester.pumpAndSettle();
  expect(find.byType(RecordEditor), findsOneWidget);
}

Future<(WorkspaceStore, DateTime)> _openCalendar(
  WidgetTester tester, {
  List<CalendarEvent> events = const [],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final platform = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
  final fixture = WorkspaceData(events: events, tasks: [], notes: []);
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
  await tester.tap(find.text('Calendar').first);
  await tester.pumpAndSettle();

  final calendar = find.byType(CalendarPage);
  final initialDay = tester.widget<CalendarPage>(calendar).date;
  final selectedDay = _otherDayInWeek(initialDay);
  final localizations = MaterialLocalizations.of(tester.element(calendar));
  await tester.tap(
    find.descendant(
      of: calendar,
      matching: find.bySemanticsLabel(
        localizations.formatMediumDate(selectedDay),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.widget<CalendarPage>(calendar).date, selectedDay);
  return (store, selectedDay);
}
