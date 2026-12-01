import 'dart:async';

import 'package:easy/calendar_page.dart';
import 'package:easy/calendar_sources/calendar_directory.dart';
import 'package:easy/calendar_sources/calendar_settings_page.dart';
import 'package:easy/calendar_sources/event_kit_calendar_adapter.dart';
import 'package:easy/main.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _calendar = CalendarIdentity(
  accountId: 'fixture-account',
  calendarId: 'fixture-calendar',
);
const _title = 'Private calendar fixture';
const _body = 'Private appointment details';

void main() {
  for (final (viewport, search) in [
    (const Size(390, 844), false),
    (const Size(1440, 900), false),
    (const Size(1440, 900), true),
  ]) {
    testWidgets(
      'Revocation clears a live Apple projection on $viewport, search $search',
      (tester) async {
        final previous = SharedPreferencesAsyncPlatform.instance;
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = viewport;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final adapter = _AppleFixture();
        addTearDown(adapter.close);
        final data = WorkspaceData(
          tasks: [],
          notes: [],
          events: [],
          sections: {
            'calendarPreferences': CalendarSourcePreferences(
              allCalendars: [_calendar],
            ).toJson(),
          },
        );
        await SharedPreferencesAsync().setString(
          'easy.workspace.v1',
          data.encode(),
        );
        await tester.pumpWidget(
          EasyApp(
            openStore: openPreferenceWorkspaceStore,
            calendarAdapter: adapter,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(_title), findsOneWidget);
        if (search) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pumpAndSettle();
          final dialog = find.byType(Dialog);
          await tester.enterText(
            find.descendant(of: dialog, matching: find.byType(TextField)),
            'Private calendar',
          );
          await tester.pump(const Duration(milliseconds: 120));
          await tester.pumpAndSettle();
          expect(
            find.descendant(of: dialog, matching: find.text(_title)),
            findsOneWidget,
          );
        } else {
          await tester.tap(find.text(_title));
          await tester.pumpAndSettle();
          expect(find.text(_body), findsOneWidget);
        }

        adapter.revoked = true;
        adapter.changed();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(adapter.queries, 2);
        expect(find.text(_title), findsNothing);
        expect(find.text(_body), findsNothing);
        if (search) {
          expect(find.byType(Dialog), findsOneWidget);
          expect(find.text('Private calendar'), findsOneWidget);
        } else if (viewport.width < 720) {
          expect(
            find.text('This Apple Calendar event is unavailable.'),
            findsOneWidget,
          );
        } else {
          expect(find.byTooltip('Close details'), findsNothing);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Calendar agenda extends its Apple window, clears revocations and follows focus',
    (tester) async {
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final today = DateUtils.dateOnly(DateTime.now());
      final anchor = DateUtils.addDaysToDate(today, 19);
      final agendaDay = DateUtils.addDaysToDate(today, 30);
      final gate = Completer<void>();
      final adapter = _AppleFixture()
        ..secondQueryGate = gate
        ..futureAppointment = DateTime(
          agendaDay.year,
          agendaDay.month,
          agendaDay.day,
          10,
        );
      addTearDown(adapter.close);
      const work = CalendarIdentity(
        accountId: 'easy-local',
        calendarId: 'work',
      );
      const personal = CalendarIdentity(
        accountId: 'easy-local',
        calendarId: 'personal',
      );
      final data = WorkspaceData(
        tasks: [],
        notes: [],
        events: [
          for (final (category, title) in [
            ('work', 'Scheduled on the work calendar'),
            ('personal', 'Scheduled on the personal calendar'),
          ])
            CalendarEvent(
              id: category,
              title: title,
              start: DateTime(
                agendaDay.year,
                agendaDay.month,
                agendaDay.day,
                9,
              ),
              end: DateTime(agendaDay.year, agendaDay.month, agendaDay.day, 10),
              category: category,
            ),
        ],
        sections: {
          'calendarPreferences': CalendarSourcePreferences(
            allCalendars: [_calendar, work, personal],
            memberships: CalendarModeMemberships({
              'work': [work],
            }),
          ).toJson(),
        },
      );
      await SharedPreferencesAsync().setString(
        'easy.workspace.v1',
        data.encode(),
      );
      await tester.pumpWidget(
        EasyApp(
          openStore: openPreferenceWorkspaceStore,
          calendarAdapter: adapter,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Calendar').first);
      await tester.pumpAndSettle();
      final timeline = find.byType(CalendarPage);
      tester.widget<CalendarPage>(timeline).onDateChanged(anchor);
      await tester.pumpAndSettle();
      expect(adapter.queries, 1);
      expect(adapter.queryWindows.single.end.isBefore(agendaDay), isTrue);

      await tester.tap(find.byKey(const ValueKey('calendar-date')));
      await tester.pumpAndSettle();
      expect(adapter.queries, 2);
      expect(adapter.queryWindows.last.start.isBefore(anchor), isTrue);
      expect(
        adapter.queryWindows.last.end.isAfter(calendarAgendaLastDay(anchor)),
        isTrue,
      );
      final agenda = find.byKey(const ValueKey('calendar-agenda-scroll'));
      Finder row(String label) =>
          find.descendant(of: agenda, matching: find.text(label));
      expect(row('Loading more calendar events…'), findsOneWidget);
      expect(row('No events in the next 14 days.'), findsNothing);

      gate.complete();
      await tester.pumpAndSettle();
      expect(row('Farther-out fixture'), findsOneWidget);
      expect(row('Scheduled on the personal calendar'), findsOneWidget);
      adapter.revoked = true;
      adapter.changed();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(adapter.queries, 3);
      expect(row('Farther-out fixture'), findsNothing);
      expect(row('Some calendars couldn’t be loaded.'), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('calendar-date')));
      await tester.pumpAndSettle();
      expect(row('Scheduled on the work calendar'), findsOneWidget);
      expect(row('Scheduled on the personal calendar'), findsNothing);
      expect(row('Some calendars couldn’t be loaded.'), findsNothing);
      expect(adapter.queries, 3);
      expect(tester.takeException(), isNull);
    },
  );
}

class _AppleFixture extends EventKitCalendarAdapter {
  final _changes = StreamController<void>.broadcast();
  bool revoked = false;
  int queries = 0;
  Completer<void>? secondQueryGate;
  DateTime? futureAppointment;
  final queryWindows = <DateTimeRange>[];

  @override
  bool get isAvailable => true;

  @override
  Future<EventKitCalendarAccess> accessStatus() async =>
      EventKitCalendarAccess.full;

  @override
  Future<EventKitCalendarAccess> requestReadAccess() =>
      throw StateError('The feed must never request access by itself.');

  @override
  Future<List<CalendarSource>> calendars() async => [
    CalendarSource(
      id: _calendar,
      name: 'Selected calendar',
      accountName: 'Fixture',
    ),
  ];

  @override
  Future<List<SourcedCalendarEvent<ExternalCalendarEvent>>> events({
    required DateTime start,
    required DateTime end,
    Iterable<CalendarIdentity>? calendars,
  }) async {
    queries++;
    queryWindows.add(DateTimeRange(start: start, end: end));
    expect(calendars?.toSet(), {_calendar});
    if (queries == 2) await secondQueryGate?.future;
    if (revoked) throw PlatformException(code: 'calendar_access');
    final now = DateTime.now();
    final future = futureAppointment;
    return [
      SourcedCalendarEvent(
        id: const CalendarOccurrenceIdentity(
          calendar: _calendar,
          eventId: 'appointment',
        ),
        event: ExternalCalendarEvent(
          title: _title,
          start: now.subtract(const Duration(minutes: 10)).toUtc(),
          end: now.add(const Duration(minutes: 50)).toUtc(),
          allDay: false,
          notes: _body,
          status: CalendarEventStatus.confirmed,
        ),
      ),
      if (future != null && !future.isBefore(start) && future.isBefore(end))
        SourcedCalendarEvent(
          id: const CalendarOccurrenceIdentity(
            calendar: _calendar,
            eventId: 'far-appointment',
          ),
          event: ExternalCalendarEvent(
            title: 'Farther-out fixture',
            start: future.toUtc(),
            end: future.add(const Duration(hours: 1)).toUtc(),
            allDay: false,
            status: CalendarEventStatus.confirmed,
          ),
        ),
    ];
  }

  @override
  Stream<void> get changes => _changes.stream;

  void changed() => _changes.add(null);

  Future<void> close() => _changes.close();
}
