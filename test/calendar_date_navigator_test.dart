import 'package:easy/calendar_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the agenda shows overlapping and upcoming events once', (
    tester,
  ) async {
    final anchor = DateTime(2026, 1, 19);
    final ongoing = CalendarEvent(
      id: 'ongoing',
      title: 'Ongoing booking',
      start: DateTime(2026, 1, 18),
      end: DateTime(2026, 1, 22),
      category: 'personal',
      allDay: true,
    );
    final appointment = _event(
      'Last included day',
      calendarAgendaLastDay(anchor),
    );
    final state = _CalendarFixture(
      anchor,
      events: [
        _event('Previously ended', DateUtils.addDaysToDate(anchor, -1)),
        ongoing,
        appointment,
        _event('Outside the window', DateUtils.addDaysToDate(anchor, 14)),
      ],
    );
    await state.mount(tester);
    await _open(tester);
    expect(state.loads, 1);
    expect(_agendaText('Ongoing booking'), findsOneWidget);
    expect(_agendaText('All day'), findsOneWidget);
    expect(_agendaText('Previously ended'), findsNothing);
    expect(_agendaText('Outside the window'), findsNothing);
    await tester.tap(_agendaText(appointment.title));
    await tester.pumpAndSettle();
    expect(state.date.value, calendarAgendaLastDay(anchor));
    expect(state.opened, [appointment]);
    expect(find.byKey(_agendaKey), findsNothing);
  });

  testWidgets('an agenda switches coverage and removes revoked rows live', (
    tester,
  ) async {
    final anchor = DateTime(2026, 1, 19);
    final state = _CalendarFixture(
      anchor,
      coverage: CalendarAgendaCoverage.loading,
    );
    await state.mount(tester);
    await _open(tester);
    expect(_agendaText('Loading more calendar events…'), findsOneWidget);
    expect(_agendaText('No events in the next 14 days.'), findsNothing);

    final event = _event(
      'Current source projection',
      calendarAgendaLastDay(anchor),
    );
    state.snapshot.value = (
      events: [event],
      coverage: CalendarAgendaCoverage.complete,
    );
    await tester.pumpAndSettle();
    expect(_agendaText(event.title), findsOneWidget);

    state.snapshot.value = (
      events: [],
      coverage: CalendarAgendaCoverage.incomplete,
    );
    await tester.pumpAndSettle();
    expect(_agendaText(event.title), findsNothing);
    expect(_agendaText('Some calendars couldn’t be loaded.'), findsOneWidget);
    expect(_agendaText('No events in the next 14 days.'), findsNothing);
    expect(state.date.value, anchor);
  });

  for (final viewport in [const Size(320, 568), const Size(568, 320)]) {
    testWidgets(
      'the date sheet fits $viewport at 200% RTL with reduced motion',
      (tester) async {
        final anchor = DateTime(2026, 1, 19);
        final state = _CalendarFixture(anchor);
        await state.mount(tester, viewport: viewport, accessible: true);
        expect(find.byTooltip('Next day'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('calendar-date')));
        await tester.pump();
        final title = _agendaText('14-day agenda');
        expect(title, findsOneWidget);
        final route = ModalRoute.of(tester.element(title));
        expect(route?.animation?.status, AnimationStatus.completed);
        await tester.tap(find.byTooltip('Next day'));
        await tester.pumpAndSettle();
        expect(state.date.value, DateTime(2026, 1, 20));
        expect(find.byKey(_agendaKey), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

const _agendaKey = ValueKey('calendar-agenda-scroll');

Finder _agendaText(String label) =>
    find.descendant(of: find.byKey(_agendaKey), matching: find.text(label));

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('calendar-date')));
  await tester.pumpAndSettle();
}

CalendarEvent _event(String title, DateTime day) => CalendarEvent(
  id: title,
  title: title,
  category: 'work',
  start: DateTime(day.year, day.month, day.day, 10),
  end: DateTime(day.year, day.month, day.day, 11),
);

class _CalendarFixture {
  _CalendarFixture(
    DateTime anchor, {
    List<CalendarEvent> events = const [],
    CalendarAgendaCoverage coverage = CalendarAgendaCoverage.complete,
  }) : date = ValueNotifier(anchor),
       snapshot = ValueNotifier((events: events, coverage: coverage));

  final ValueNotifier<DateTime> date;
  final ValueNotifier<
    ({List<CalendarEvent> events, CalendarAgendaCoverage coverage})
  >
  snapshot;
  final opened = <CalendarEvent>[];
  int loads = 0;

  Future<void> mount(
    WidgetTester tester, {
    Size viewport = const Size(390, 844),
    bool accessible = false,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: accessible
            ? (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2),
                  disableAnimations: true,
                ),
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: child!,
                ),
              )
            : null,
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: date,
            builder: (context, day, _) => ValueListenableBuilder(
              valueListenable: snapshot,
              builder: (context, view, _) => CalendarPage(
                date: day,
                events: view.events,
                agendaCoverage: view.coverage,
                onDateChanged: (day) => date.value = day,
                onEventTap: opened.add,
                onLoadAgenda: () => loads++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}
