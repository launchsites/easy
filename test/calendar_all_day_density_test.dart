import 'dart:ui' show SemanticsAction;

import 'package:easy/calendar_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _date = DateTime(2026, 1, 19);
final _group = find.byKey(ValueKey(('calendar-all-day-group', _date)));
const _agendaKey = ValueKey('calendar-agenda-scroll');

void main() {
  testWidgets('three all-day events stay directly available', (tester) async {
    final events = List.generate(3, _allDay);
    final opened = <CalendarEvent>[];
    await _show(tester, events, onOpen: opened.add);

    expect(_group, findsNothing);
    for (final event in events) {
      expect(find.text(event.title), findsOneWidget);
    }
    await tester.tap(find.text(events.last.title));
    expect(opened, [same(events.last)]);
  });

  testWidgets(
    'a crowded weekday keeps the time grid and supports keyboard browsing',
    (tester) async {
      final allDay = List.generate(80, _allDay);
      final opened = <CalendarEvent>[];
      await _show(tester, [...allDay, _timed()], onOpen: opened.add);

      expect(find.text('All-day fixture 0'), findsOneWidget);
      expect(find.text('All-day fixture 1'), findsOneWidget);
      expect(find.text('All-day fixture 2'), findsNothing);
      expect(find.text('All-day fixture 79'), findsNothing);
      expect(_timedCard().hitTestable(), findsOneWidget);
      final action = find.bySemanticsLabel('Browse 80 all-day events');
      expect(
        tester
            .getSemantics(action)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );

      await _tabTo(tester, _group);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('All-day events'), findsOneWidget);
      expect(_agendaText('Timed fixture'), findsNothing);
      final firstRow = find.ancestor(
        of: _agendaText(allDay.first.title),
        matching: find.byType(ListTile),
      );
      await _tabTo(tester, firstRow);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened, [same(allDay.first)]);
      expect(opened.single.recurringSeriesId, 'test-weekly');
    },
  );

  testWidgets(
    'the compact phone group reaches the last read-only all-day event',
    (tester) async {
      final events = List.generate(80, _allDay);
      final next = DateUtils.addDaysToDate(_date, 1);
      final opened = <CalendarEvent>[];
      await _show(
        tester,
        [...events, _timed(), _allDay(80, date: next)],
        onOpen: opened.add,
        viewport: const Size(320, 568),
        textScale: 2,
      );

      expect(tester.getSize(_group).height, 44);
      expect(_group.hitTestable(), findsOneWidget);
      expect(find.text('+79'), findsOneWidget);
      expect(find.text(events[1].title), findsNothing);
      expect(_timedCard().hitTestable(), findsOneWidget);
      await tester.tap(_group);
      await tester.pumpAndSettle();
      expect(find.text('All-day events'), findsOneWidget);
      expect(_agendaText('All-day fixture 80'), findsNothing);
      expect(_agendaText('Timed fixture'), findsNothing);
      final last = _agendaText(events.last.title);
      final scrollable = find.descendant(
        of: find.byKey(_agendaKey),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        last.hitTestable(),
        240,
        scrollable: scrollable,
        maxScrolls: 90,
      );
      await tester.pumpAndSettle();
      expect(last.hitTestable(), findsOneWidget);
      await tester.tap(last);
      await tester.pumpAndSettle();

      expect(opened, [same(events.last)]);
      expect(opened.single.isReadOnly, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (width, scale, visible) in const [
    (320.0, 1.0, 2),
    (390.0, 1.0, 2),
    (390.0, 2.0, 1),
  ]) {
    testWidgets('long all-day previews fit at $width px and $scale text', (
      tester,
    ) async {
      final events = List.generate(
        8,
        (index) => _allDay(index, longTitle: true),
      );
      await _show(
        tester,
        [...events, _timed()],
        onOpen: (_) {},
        viewport: Size(width, 568),
        textScale: scale,
      );
      expect(_group.hitTestable(), findsOneWidget);
      expect(_timedCard().hitTestable(), findsOneWidget);
      expect(find.text('+${events.length - visible}'), findsOneWidget);
      final strip = find.ancestor(
        of: _group,
        matching: find.byType(SingleChildScrollView),
      );
      final bounds = tester.getRect(strip);
      expect(bounds.height, lessThanOrEqualTo(96));
      for (final event in events.take(visible)) {
        final chip = find.ancestor(
          of: find.text(event.title),
          matching: find.byType(InkWell),
        );
        final row = tester.getRect(chip);
        expect(row.top, greaterThanOrEqualTo(bounds.top));
        expect(row.bottom, lessThanOrEqualTo(bounds.bottom));
      }
      expect(find.text(events[visible].title), findsNothing);
    });
  }
}

Finder _timedCard() => find.byWidgetPredicate(
  (widget) =>
      widget is Tooltip &&
      (widget.message?.startsWith('Timed fixture,') ?? false),
);

Finder _agendaText(String title) =>
    find.descendant(of: find.byKey(_agendaKey), matching: find.text(title));

CalendarEvent _allDay(int index, {DateTime? date, bool longTitle = false}) {
  final start = date ?? _date;
  return CalendarEvent(
    id: 'all-day-$index',
    title: longTitle
        ? 'All-day fixture $index from an imported workspace'
        : 'All-day fixture $index',
    start: start,
    end: DateUtils.addDaysToDate(start, 1),
    category: 'work',
    allDay: true,
    recurringSeriesId: index == 0 ? 'test-weekly' : null,
    sourceLabel: index == 79 ? 'Imported synthetic calendar' : null,
  );
}

CalendarEvent _timed() => CalendarEvent(
  id: 'timed',
  title: 'Timed fixture',
  start: DateTime(_date.year, _date.month, _date.day, 8, 30),
  end: DateTime(_date.year, _date.month, _date.day, 9, 20),
  category: 'work',
);

Future<void> _tabTo(WidgetTester tester, Finder target) async {
  final root = tester.element(target);
  for (var attempt = 0; attempt < 24; attempt++) {
    var inside = false;
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
      ancestor,
    ) {
      inside = identical(ancestor, root);
      return !inside;
    });
    if (inside) return;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  fail('The calendar control was not reachable by Tab.');
}

Future<void> _show(
  WidgetTester tester,
  List<CalendarEvent> events, {
  required ValueChanged<CalendarEvent> onOpen,
  Size viewport = const Size(1440, 900),
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: CalendarPage(
          date: _date,
          onDateChanged: (_) {},
          events: events,
          onEventTap: onOpen,
          onEditTimedEvent: (_, _) {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
