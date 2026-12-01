import 'package:easy/calendar_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final monday = DateTime(2024, 1, 8);

  testWidgets('week drag previews a rounded range and stays on its first day', (
    tester,
  ) async {
    final wednesday = DateTime(2024, 1, 10);
    final thursday = DateTime(2024, 1, 11);
    final ranges = <DateTimeRange>[];
    final selected = await _mount(tester, monday, ranges.add);
    final startColumn = tester.getRect(_column(wednesday));
    final otherColumn = tester.getRect(_column(thursday));
    final start = Offset(startColumn.center.dx, startColumn.top + 68 * .95);
    final end = Offset(otherColumn.center.dx, startColumn.top + 157 * .95);

    final drag = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(0, 30));
    await drag.moveTo(end);
    await tester.pump();

    expect(ranges, isEmpty);
    expect(find.text('9:15 AM–10:30 AM'), findsOneWidget);
    expect(
      find.descendant(of: _column(wednesday), matching: _preview),
      findsOneWidget,
    );
    await drag.up();
    await tester.pumpAndSettle();

    expect(_preview, findsNothing);
    expect(selected.value, monday);
    expect(ranges, [
      DateTimeRange(
        start: DateTime(2024, 1, 10, 9, 15),
        end: DateTime(2024, 1, 10, 10, 30),
      ),
    ]);
  });

  testWidgets('single-day desktop drags up and preserves existing event taps', (
    tester,
  ) async {
    final event = _event('Existing event', monday, 9);
    final ranges = <DateTimeRange>[];
    CalendarEvent? opened;
    await _mount(
      tester,
      monday,
      ranges.add,
      width: 740,
      events: [event],
      onEventTap: (event) => opened = event,
    );

    final card = find.text(event.title);
    await tester.drag(
      card,
      const Offset(0, 110),
      kind: PointerDeviceKind.mouse,
    );
    expect(ranges, isEmpty);
    await tester.tap(card, kind: PointerDeviceKind.mouse);
    expect(opened, same(event));

    final column = tester.getRect(_column(monday));
    Offset at(int minute) =>
        Offset(column.center.dx, column.top + minute * 53 / 60);
    final start = at(10 * 60 + 49);
    final end = at(10 * 60 + 17);
    final drag = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(end);
    await drag.up();
    await tester.pumpAndSettle();

    expect(ranges, [
      DateTimeRange(
        start: DateTime(2024, 1, 8, 10, 15),
        end: DateTime(2024, 1, 8, 10, 45),
      ),
    ]);
  });

  testWidgets('canceled, secondary and same-slot drags leave no draft', (
    tester,
  ) async {
    final ranges = <DateTimeRange>[];
    await _mount(tester, monday, ranges.add);
    final column = tester.getRect(_column(monday));
    final origin = Offset(column.center.dx, column.top + 57);

    final canceled = await tester.startGesture(
      origin,
      kind: PointerDeviceKind.mouse,
    );
    await canceled.moveBy(const Offset(0, 50));
    await tester.pump();
    expect(_preview, findsOneWidget);
    await canceled.cancel();
    await tester.pump();
    expect(_preview, findsNothing);

    final rightButton = await tester.startGesture(
      origin,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await rightButton.moveBy(const Offset(0, 70));
    await rightButton.up();
    await tester.dragFrom(
      origin,
      const Offset(0, 3),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(ranges, isEmpty);
    expect(_preview, findsNothing);
  });

  testWidgets('mobile touch swipes never invoke the desktop callback', (
    tester,
  ) async {
    final ranges = <DateTimeRange>[];
    final selected = await _mount(tester, monday, ranges.add, width: 390);

    expect(_column(monday), findsNothing);
    await tester.dragFrom(const Offset(315, 290), const Offset(-180, 0));
    await tester.pumpAndSettle();

    expect(selected.value, DateTime(2024, 1, 9));
    expect(ranges, isEmpty);
  });

  testWidgets(
    'moving a saved event previews in the new lane and permits an overlap',
    (tester) async {
      final wednesday = DateTime(2024, 1, 10);
      final original = _event('Move me', monday, 9);
      final collision = _event('Already booked', wednesday, 10);
      final edits = <(CalendarEvent, DateTimeRange?)>[];
      await _mount(
        tester,
        monday,
        (_) {},
        events: [original, collision],
        onEdit: (event, timing) => edits.add((event, timing)),
      );
      final start = tester.getCenter(_savedCard(monday, original));
      final dayShift =
          tester.getCenter(_column(wednesday)).dx -
          tester.getCenter(_column(monday)).dx;
      final mouse = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, 24));
      await mouse.moveTo(start + Offset(dayShift, 57));
      await tester.pump();
      expect(
        find.byKey(ValueKey(('calendar-saved-preview', wednesday))),
        findsOneWidget,
      );
      expect(edits, isEmpty);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(edits, [
        (original, DateTimeRange(start: collision.start, end: collision.end)),
      ]);
      expect(
        find.byKey(ValueKey(('calendar-saved-preview', wednesday))),
        findsNothing,
      );
    },
  );

  testWidgets(
    'a saved edge changes only its endpoint and cancel keeps the last result',
    (tester) async {
      final original = _event('Adjust edge', monday, 9);
      final edits = <DateTimeRange?>[];
      await _mount(
        tester,
        monday,
        (_) {},
        events: [original],
        onEdit: (_, timing) => edits.add(timing),
      );
      final card = tester.getRect(_savedCard(monday, original));
      final top = Offset(card.center.dx, card.top + 3);
      final first = await tester.startGesture(
        top,
        kind: PointerDeviceKind.mouse,
      );
      await first.moveBy(const Offset(0, -28.5));
      await first.up();
      await tester.pumpAndSettle();
      expect(edits, [
        DateTimeRange(start: DateTime(2024, 1, 8, 8, 30), end: original.end),
      ]);

      final bottom = Offset(card.center.dx, card.bottom - 3);
      final second = await tester.startGesture(
        bottom,
        kind: PointerDeviceKind.mouse,
      );
      await second.moveBy(const Offset(0, 20));
      await second.moveBy(const Offset(0, 8.5));
      await tester.pump();
      expect(
        find.byKey(ValueKey(('calendar-saved-preview', monday))),
        findsOneWidget,
      );
      await second.cancel();
      await tester.pumpAndSettle();
      expect(edits, hasLength(1));
      expect(
        find.byKey(ValueKey(('calendar-saved-preview', monday))),
        findsNothing,
      );

      final third = await tester.startGesture(
        bottom,
        kind: PointerDeviceKind.mouse,
      );
      await third.moveBy(const Offset(0, 28.5));
      await third.up();
      await tester.pumpAndSettle();
      expect(
        edits.last,
        DateTimeRange(start: original.start, end: DateTime(2024, 1, 8, 10, 30)),
      );
    },
  );

  testWidgets('a move can cross midnight while keeping the elapsed duration', (
    tester,
  ) async {
    final wednesday = DateTime(2024, 1, 10);
    final original = CalendarEvent(
      id: 'late',
      title: 'Late reservation',
      start: DateTime(2024, 1, 8, 22, 30),
      end: DateTime(2024, 1, 8, 23, 45),
      category: 'work',
    );
    final edits = <DateTimeRange?>[];
    await _mount(
      tester,
      monday,
      (_) {},
      events: [original],
      onEdit: (_, timing) => edits.add(timing),
    );
    await tester.ensureVisible(_savedCard(monday, original));
    await tester.pumpAndSettle();
    final card = tester.getRect(_savedCard(monday, original));
    final start = Offset(card.center.dx, card.top + 12);
    final dayShift =
        tester.getCenter(_column(wednesday)).dx -
        tester.getCenter(_column(monday)).dx;
    final mouse = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveTo(start + Offset(dayShift, 57));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(
      edits.single,
      DateTimeRange(
        start: DateTime(2024, 1, 10, 23, 30),
        end: DateTime(2024, 1, 11, 0, 45),
      ),
    );
  });

  testWidgets('an RTL horizontal move keeps an off-grid time and seconds', (
    tester,
  ) async {
    final tuesday = DateTime(2024, 1, 9);
    final original = CalendarEvent(
      id: 'off-grid',
      title: 'Precise arrival',
      category: 'work',
      start: DateTime(2024, 1, 8, 9, 7, 23),
      end: DateTime(2024, 1, 8, 10, 16, 45),
    );
    final edits = <DateTimeRange?>[];
    await _mount(
      tester,
      monday,
      (_) {},
      events: [original],
      direction: TextDirection.rtl,
      onEdit: (_, timing) => edits.add(timing),
    );
    final start = tester.getCenter(_savedCard(monday, original));
    final sameDay = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await sameDay.moveBy(const Offset(24, 0));
    await sameDay.up();
    await tester.pumpAndSettle();
    expect(edits, isEmpty);

    final dayShift =
        tester.getCenter(_column(tuesday)).dx -
        tester.getCenter(_column(monday)).dx;
    expect(dayShift, lessThan(0));
    final nextDay = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await nextDay.moveBy(Offset(dayShift, 0));
    await nextDay.up();
    await tester.pumpAndSettle();
    expect(
      edits.single,
      DateTimeRange(
        start: DateTime(2024, 1, 9, 9, 7, 23),
        end: DateTime(2024, 1, 9, 10, 16, 45),
      ),
    );
  });

  testWidgets(
    'F2 opens an exact editor for a focused local event and preserves read-only taps',
    (tester) async {
      final editable = _event('Local event', monday, 9);
      final external = CalendarEvent(
        id: 'external',
        title: 'External event',
        start: DateTime(2024, 1, 8, 11),
        end: DateTime(2024, 1, 8, 12),
        category: 'work',
        sourceLabel: 'Apple Calendar',
      );
      final edits = <(CalendarEvent, DateTimeRange?)>[];
      CalendarEvent? opened;
      await _mount(
        tester,
        monday,
        (_) {},
        events: [editable, external],
        onEventTap: (event) => opened = event,
        onEdit: (event, timing) => edits.add((event, timing)),
      );
      Focus.of(tester.element(find.text(editable.title))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      expect(edits, [(editable, null)]);
      tester.semantics.customAction(
        find.semantics.byLabel(RegExp(r'^Local event,')),
        const CustomSemanticsAction(label: 'Adjust event time'),
      );
      expect(edits, [(editable, null), (editable, null)]);
      expect(_savedCard(monday, external), findsNothing);
      await tester.drag(
        find.text(external.title),
        const Offset(0, 45),
        kind: PointerDeviceKind.mouse,
      );
      await tester.tap(
        find.text(external.title),
        kind: PointerDeviceKind.mouse,
      );
      expect(opened, same(external));
      expect(edits, hasLength(2));
    },
  );

  testWidgets(
    'a mobile long press reaches the exact editor without moving the record',
    (tester) async {
      final event = _event('Mobile event', monday, 9);
      final edits = <(CalendarEvent, DateTimeRange?)>[];
      await _mount(
        tester,
        monday,
        (_) {},
        width: 390,
        events: [event],
        onEdit: (record, timing) => edits.add((record, timing)),
      );
      expect(_savedCard(monday, event), findsNothing);
      await tester.longPress(find.text(event.title));
      expect(edits, [(event, null)]);
    },
  );

  final first = DateTime.utc(2026, 11, 1, 5, 30).toLocal();
  final second = DateTime.utc(2026, 11, 1, 6, 30).toLocal();
  final easternFold =
      first.hour == 1 &&
      second.hour == 1 &&
      first.timeZoneOffset != second.timeZoneOffset;
  testWidgets('a civil week refuses an ambiguous wall time during fallback', (
    tester,
  ) async {
    final sunday = DateTime(2026, 11, 1);
    final saturday = DateTime(2026, 10, 31);
    final ranges = <DateTimeRange>[];
    await _mount(
      tester,
      sunday,
      ranges.add,
      events: [_event('Early booking', saturday, 0)],
    );
    final column = tester.getRect(_column(sunday));
    Offset at(int minute) =>
        Offset(column.center.dx, column.top + minute * .95);

    final drag = await tester.startGesture(
      at(75),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(at(135));
    await tester.pump();
    expect(find.text('Choose another time'), findsOneWidget);
    await drag.up();
    expect(ranges, isEmpty);

    final exact = await tester.startGesture(
      at(30),
      kind: PointerDeviceKind.mouse,
    );
    await exact.moveTo(at(135));
    await exact.up();
    await tester.pumpAndSettle();
    expect(ranges.single.start.toUtc(), DateTime.utc(2026, 11, 1, 4, 30));
    expect(ranges.single.end.toUtc(), DateTime.utc(2026, 11, 1, 7, 15));
  }, skip: !easternFold);

  testWidgets('a saved event cannot be dropped into an ambiguous week slot', (
    tester,
  ) async {
    final sunday = DateTime(2026, 11, 1);
    final saturday = DateTime(2026, 10, 31);
    final original = CalendarEvent(
      id: 'fold',
      title: 'Saturday event',
      start: DateTime(2026, 10, 31, 0, 30),
      end: DateTime(2026, 10, 31, 1, 30),
      category: 'work',
    );
    final edits = <DateTimeRange?>[];
    await _mount(
      tester,
      sunday,
      (_) {},
      events: [original],
      onEdit: (_, timing) => edits.add(timing),
    );
    final start = tester.getCenter(_savedCard(saturday, original));
    final dayShift =
        tester.getCenter(_column(sunday)).dx -
        tester.getCenter(_column(saturday)).dx;
    final mouse = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(0, 24));
    await mouse.moveTo(start + Offset(dayShift, 57));
    await tester.pump();
    expect(find.text('Choose another time'), findsOneWidget);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(edits, isEmpty);
  }, skip: !easternFold);

  testWidgets(
    'the elapsed day can move to the later occurrence of a repeated hour',
    (tester) async {
      final sunday = DateTime(2026, 11, 1);
      final original = CalendarEvent(
        id: 'day-fold',
        title: 'Repeated hour',
        category: 'work',
        start: first,
        end: first.add(const Duration(hours: 1)),
      );
      final edits = <DateTimeRange?>[];
      await _mount(
        tester,
        sunday,
        (_) {},
        width: 740,
        events: [original],
        onEdit: (_, timing) => edits.add(timing),
      );
      final card = _savedCard(sunday, original);
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.drag(
        card,
        const Offset(0, 53),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(edits.single?.start.toUtc(), DateTime.utc(2026, 11, 1, 6, 30));
      expect(edits.single?.end.toUtc(), DateTime.utc(2026, 11, 1, 7, 30));
    },
    skip: !easternFold,
  );
}

Finder _column(DateTime date) =>
    find.byKey(ValueKey(('calendar-selection', date)));

Finder _savedCard(DateTime date, CalendarEvent event) =>
    find.byKey(ValueKey(('calendar-saved-event', date, event.id)));

final _preview = find.byKey(const ValueKey('calendar-selection-preview'));

CalendarEvent _event(String title, DateTime date, int hour) {
  final start = DateTime(date.year, date.month, date.day, hour);
  return CalendarEvent(
    id: title,
    title: title,
    start: start,
    end: start.add(const Duration(hours: 1)),
    category: 'work',
  );
}

Future<ValueNotifier<DateTime>> _mount(
  WidgetTester tester,
  DateTime date,
  ValueChanged<DateTimeRange> onCreate, {
  double width = 1110,
  List<CalendarEvent> events = const [],
  ValueChanged<CalendarEvent>? onEventTap,
  void Function(CalendarEvent, DateTimeRange?)? onEdit,
  TextDirection direction = TextDirection.ltr,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final selected = ValueNotifier(date);
  addTearDown(selected.dispose);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) =>
          Directionality(textDirection: direction, child: child!),
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: selected,
          builder: (_, date, _) => CalendarPage(
            date: date,
            onDateChanged: (date) => selected.value = date,
            events: events,
            onEventTap: onEventTap ?? (_) {},
            onCreateTimedEvent: onCreate,
            onEditTimedEvent: onEdit,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return selected;
}
