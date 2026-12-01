import 'package:easy/calendar_page.dart';
import 'package:easy/calendar_sources/ics_calendar.dart';
import 'package:easy/calendar_sources/internal_recurrence.dart';
import 'package:easy/capture/typed_calendar_series.dart';
import 'package:easy/capture_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 9, 20);

  EventCaptureText parse(String input, {DateTime? anchor}) =>
      parseTypedCalendarEvent(
        input,
        date: DateTime(2030, 1, 3),
        now: anchor ?? now,
      );

  test('office-style weekly entries start at their next civil slot', () {
    for (final input in [
      'every Tuesday 19:00 boxing',
      'boxing every Tuesday 19:00',
    ]) {
      final boxing = parse(input);
      expect(boxing.title, 'boxing', reason: input);
      expect(boxing.repeatWeekday, DateTime.tuesday, reason: input);
      expect(boxing.date, DateTime(2026, 11, 10), reason: input);
      expect(boxing.start, DateTime(2026, 11, 10, 19), reason: input);
      expect(boxing.end, DateTime(2026, 11, 10, 20), reason: input);
      expect(boxing.error, isNull, reason: input);
    }
    final lesson = parse('every Monday 6pm–7pm class');
    expect(lesson.title, 'class');
    expect(lesson.repeatWeekday, DateTime.monday);
    expect(lesson.start, DateTime(2026, 11, 16, 18));
    expect(lesson.end, DateTime(2026, 11, 16, 19));
    expect(lesson.error, isNull);

    final occurrenceToday = parse(
      'every Monday 6pm–7pm class',
      anchor: DateTime(2026, 11, 9, 17),
    );
    expect(occurrenceToday.start, DateTime(2026, 11, 9, 18));
  });

  test(
    'a weekly entry can be all-day, overnight or have an explicit duration',
    () {
      final allDay = parse('every Monday all day Planning');
      expect(allDay.title, 'Planning');
      expect(allDay.allDay, isTrue);
      expect(allDay.repeatWeekday, DateTime.monday);
      expect(allDay.date, DateTime(2026, 11, 9));
      expect(allDay.start, isNull);
      expect(allDay.error, isNull);
      final overnight = parse('every Friday 11pm–1am Shift');
      expect(overnight.start, DateTime(2026, 11, 13, 23));
      expect(overnight.end, DateTime(2026, 11, 14, 1));
      expect(overnight.error, isNull);
      final duration = parse('every Saturday 9am Practice for 75m @Studio');
      expect(duration.location, 'Studio');
      expect(duration.end, DateTime(2026, 11, 14, 10, 15));
      expect(duration.duration, const Duration(minutes: 75));
      expect(duration.error, isNull);
    },
  );

  test('unclear recurrence entries do not downgrade to a single event', () {
    for (final input in [
      'every Monday class',
      'every Monday 2026-11-16 19:00 class',
      'every Monday tomorrow 19:00 class',
      'boxing every Tuesday at 7',
      'every second Tuesday 19:00 boxing',
      'every Friday all day Holiday @UTC',
    ]) {
      final parsed = parse(input);
      expect(parsed.error, isNotNull, reason: input);
      expect(parsed.start, isNull, reason: input);
    }
    final plain = parse('Dinner 7pm @Studio');
    expect(plain.start, DateTime(2030, 1, 3, 19));
    expect(plain.end, isNull);
    expect(plain.location, 'Studio');
    expect(plain.repeatWeekday, isNull);
  });

  test(
    'named timing uses the requested date and refuses ambiguous instants',
    () {
      final explicit = parse(
        'today 18:30 Call @America/New_York',
        anchor: DateTime.utc(2026, 11, 10, 0, 15),
      );
      expect(explicit.date, DateTime.utc(2026, 11, 9));
      expect(explicit.zone?.id, 'America/New_York');
      expect(explicit.start, DateTime.utc(2026, 11, 9, 23, 30));
      expect(explicit.end, DateTime.utc(2026, 11, 10, 0, 30));
      expect(explicit.error, isNull);

      final gap = parse('2026-03-08 02:30 Call @America/New_York');
      final fold = parse('2026-11-01 01:30 Call @America/New_York');
      expect(gap.start, isNull);
      expect(gap.error, contains('skipped'));
      expect(fold.start, isNull);
      expect(fold.error, contains('twice'));
      final utc = parse('2026-11-01 01:30 Call @UTC');
      expect(utc.error, isNull);
      expect(utc.start, DateTime.utc(2026, 11, 1, 1, 30));
      expect(utc.end, DateTime.utc(2026, 11, 1, 2, 30));

      final weeklyGap = parse(
        'every Sunday 01:30 Call @America/New_York',
        anchor: DateTime.utc(2026, 3, 7, 14),
      );
      expect(weeklyGap.error, contains('skipped'));
      expect(weeklyGap.end, isNull);
      final laterSunday = parse(
        'every Sunday 01:30 Call @America/New_York',
        anchor: DateTime.utc(2026, 11, 1, 6, 45),
      );
      expect(laterSunday.error, isNull);
      expect(laterSunday.start, DateTime.utc(2026, 11, 8, 6, 30));
    },
  );

  test('one persisted series projects stable named wall time across DST', () {
    final parsed = parse(
      'every Tuesday 19:00 Boxing @America/New_York',
      anchor: DateTime.utc(2026, 3, 2, 20),
    );
    expect(parsed.error, isNull);
    final anchor = CalendarEvent(
      id: 'repeat-boxing',
      title: parsed.title,
      start: parsed.start!,
      end: parsed.end!,
      category: 'fitness',
    );
    final review = TypedCalendarSeries(
      original: anchor,
      weekday: parsed.repeatWeekday!,
      zone: parsed.zone,
    );
    expect(review.original, same(anchor));
    expect(review.series.id, anchor.id);
    final saved = InternalRecurringEvent.fromJson(review.series.toJson());
    expect(saved.rule.weekdays, [DateTime.tuesday]);
    expect(saved.event.start.kind, IcsDateTimeKind.zoned);
    expect(saved.event.start.timeZoneId, 'America/New_York');
    final instances = saved.occurrences(
      windowStart: DateTime.utc(2026, 3, 1),
      windowEnd: DateTime.utc(2026, 3, 12),
      limit: 2,
    );
    expect(instances.map((entry) => entry.start.toUtc()), [
      DateTime.utc(2026, 3, 4, 0),
      DateTime.utc(2026, 3, 10, 23),
    ]);
    expect(instances.map((entry) => entry.event.start.components.hour), [
      19,
      19,
    ]);
  });
}
