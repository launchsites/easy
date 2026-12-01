import 'dart:ui' show SemanticsAction;

import 'package:easy/calendar_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'a group reuses its lowest free lane and isolated rows keep full width',
    (tester) async {
      final day = DateTime(2026, 1, 19);
      await _mount(tester, day, [
        _event('Long booking', day, 9, 11),
        _event('Earlier companion', day, 9.25, 9.75),
        _event('Later companion', day, 10, 10.5),
        _event('Isolated booking', day, 12, 13),
      ]);
      final long = tester.getRect(_card(day, 'Long booking'));
      final earlier = tester.getRect(_card(day, 'Earlier companion'));
      final later = tester.getRect(_card(day, 'Later companion'));
      final isolated = tester.getRect(_card(day, 'Isolated booking'));

      expect(earlier.left, greaterThan(long.left));
      expect(earlier.left, later.left);
      expect(earlier.width, later.width);
      expect(isolated.left, long.left);
      expect(isolated.width, greaterThan(long.width * 1.9));
      expect(_summary(day, 'Long booking'), findsNothing);
    },
  );

  testWidgets(
    'five thousand overlaps retain a usable timeline and an accessible complete group',
    (tester) async {
      final day = DateTime(2026, 1, 19);
      final selected = DateUtils.addDaysToDate(day, 2);
      final overlaps = List.generate(
        5000,
        (index) => _event('Booking $index', day, 9, 10),
      );
      final opened = <CalendarEvent>[];
      final dates = <DateTime>[];
      await _mount(
        tester,
        selected,
        [...overlaps, _event('Outside this overlap', day, 12, 13)],
        onOpen: opened.add,
        onDateChanged: dates.add,
      );
      final marker = _summary(day, 'Booking 0');
      expect(marker, findsOneWidget);
      expect(tester.getSize(marker).width, greaterThanOrEqualTo(32));
      expect(tester.getSize(marker).height, greaterThanOrEqualTo(44));
      expect(_card(day, 'Booking 0'), findsOneWidget);
      expect(_card(day, 'Booking 1'), findsOneWidget);
      expect(_card(day, 'Booking 2'), findsNothing);
      expect(_card(day, 'Booking 4999'), findsNothing);
      expect(_card(day, 'Outside this overlap'), findsOneWidget);

      final accessible = find.bySemanticsLabel(
        'Browse 5,000 overlapping events',
      );
      expect(
        tester
            .getSemantics(accessible)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
      tester.semantics.tap(
        find.semantics.byLabel('Browse 5,000 overlapping events'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Overlapping events'), findsOneWidget);
      expect(_groupText('Outside this overlap'), findsNothing);
      final rows = find.descendant(
        of: find.byKey(_groupKey),
        matching: find.byType(ListTile),
      );
      expect(rows.evaluate().length, lessThan(30));
      expect(dates, isEmpty);
      await tester.tap(_groupText('Booking 2'));
      await tester.pumpAndSettle();
      expect(dates, [day]);
      expect(opened, [same(overlaps[2])]);
    },
  );

  testWidgets('a narrow mobile overlap can browse every row', (tester) async {
    final day = DateTime(2026, 1, 19);
    final overlaps = List.generate(
      18,
      (index) => _event('Mobile booking $index', day, 9, 10),
    );
    final opened = <CalendarEvent>[];
    await _mount(
      tester,
      day,
      overlaps,
      viewport: const Size(320, 568),
      onOpen: opened.add,
    );
    final marker = _summary(day, 'Mobile booking 0');
    expect(marker, findsOneWidget);
    expect(tester.getSize(marker).width, greaterThanOrEqualTo(48));
    await tester.tap(marker);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      _groupText('Mobile booking 17'),
      250,
      scrollable: find.descendant(
        of: find.byKey(_groupKey),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(_groupText('Mobile booking 17'));
    await tester.pumpAndSettle();
    expect(opened, [same(overlaps.last)]);
    expect(tester.takeException(), isNull);
  });

  final fold = DateTime(2026, 11, 1);
  final eastern =
      DateUtils.addDaysToDate(fold, 1).difference(fold).inHours == 25 &&
      DateTime.utc(2026, 11, 1, 5, 30).toLocal().hour == 1;
  testWidgets(
    'a repeated civil hour keeps distinct instants and stable overlap lanes',
    (tester) async {
      final early = _atInstants(
        'First occurrence',
        DateTime.utc(2026, 11, 1, 5, 40),
        DateTime.utc(2026, 11, 1, 5, 55),
      );
      final later = _atInstants(
        'Second occurrence',
        DateTime.utc(2026, 11, 1, 6, 15),
        DateTime.utc(2026, 11, 1, 6, 55),
      );
      final neighboring = _atInstants(
        'Neighbor in repeated hour',
        DateTime.utc(2026, 11, 1, 6, 35),
        DateTime.utc(2026, 11, 1, 6, 50),
      );
      await _mount(tester, fold, [early, later, neighboring]);
      expect(
        tester.getRect(_card(fold, later.id)).left,
        lessThan(tester.getRect(_card(fold, neighboring.id)).left),
      );
      await tester.tap(_summary(fold, later.id));
      await tester.pumpAndSettle();
      expect(_groupText(early.title), findsOneWidget);
      expect(_groupText(later.title), findsOneWidget);
      expect(_groupText(neighboring.title), findsOneWidget);
      expect(_groupText('1:40 AM EDT–1:55 AM EDT'), findsOneWidget);
      expect(_groupText('1:15 AM EST–1:55 AM EST'), findsOneWidget);
    },
    skip: !eastern,
  );
}

const _groupKey = ValueKey('calendar-agenda-scroll');

Finder _card(DateTime day, String id) =>
    find.byKey(ValueKey(('calendar-saved-event', day, id)));

Finder _summary(DateTime day, String id) =>
    find.byKey(ValueKey(('calendar-overlap', day, id)));

Finder _groupText(String label) =>
    find.descendant(of: find.byKey(_groupKey), matching: find.text(label));

CalendarEvent _event(String title, DateTime day, num from, num until) =>
    _atInstants(
      title,
      DateTime(day.year, day.month, day.day, 0, (from * 60).round()),
      DateTime(day.year, day.month, day.day, 0, (until * 60).round()),
    );

CalendarEvent _atInstants(String title, DateTime start, DateTime end) =>
    CalendarEvent(
      id: title,
      title: title,
      start: start,
      end: end,
      category: 'work',
    );

Future<void> _mount(
  WidgetTester tester,
  DateTime day,
  List<CalendarEvent> events, {
  Size viewport = const Size(1110, 844),
  ValueChanged<CalendarEvent>? onOpen,
  ValueChanged<DateTime>? onDateChanged,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CalendarPage(
          date: day,
          events: events,
          onDateChanged: onDateChanged ?? (_) {},
          onEventTap: onOpen ?? (_) {},
          onEditTimedEvent: (_, _) {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
