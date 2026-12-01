import 'dart:convert';

import 'package:easy/calendar_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final (width, count) in [
    (1110.0, 250),
    (1110.0, 1500),
    (1110.0, 5000),
    (390.0, 1500),
  ]) {
    testWidgets('dense $width by $count', (tester) async {
      final date = DateTime(2026, 1, 19);
      final events = List<CalendarEvent>.generate(
        count,
        (index) => CalendarEvent(
          id: 'benchmark-$index',
          title: 'Synthetic booking $index',
          start: DateTime(2026, 1, 19, 9),
          end: DateTime(2026, 1, 19, 10),
          category: 'work',
        ),
      );
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final runs = <int>[];
      int mounted = 0;
      int summaries = 0;
      for (var attempt = 0; attempt < 3; attempt++) {
        await tester.pumpWidget(const SizedBox());
        final clock = Stopwatch()..start();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CalendarPage(
                date: date,
                events: events,
                onDateChanged: (_) {},
                onEventTap: (_) {},
                onEditTimedEvent: (_, _) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        runs.add(clock.elapsedMicroseconds);
        mounted = find
            .byWidgetPredicate(
              (widget) =>
                  widget is Tooltip &&
                  (widget.message?.startsWith('Synthetic booking ') ?? false),
            )
            .evaluate()
            .length;
        summaries = find
            .byWidgetPredicate(
              (widget) =>
                  widget is Tooltip &&
                  (widget.message?.endsWith('overlapping events') ?? false),
            )
            .evaluate()
            .length;
        expect(tester.takeException(), isNull);
      }
      // Result times are real wall microseconds in a widget test, without GPU.
      // ignore: avoid_print
      print(
        'CALENDAR_PROBE ${jsonEncode({'viewportWidth': width, 'events': count, 'mountedCards': mounted, 'mountedSummaries': summaries, 'elapsedMicros': runs})}',
      );
    });
  }
}
