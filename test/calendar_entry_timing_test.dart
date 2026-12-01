import 'package:easy/capture/calendar_entry_timing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('weekly lead-in preserves the event text and ordinary locations', () {
    final result = readCalendarEntryTiming('every Tues., 19:00 boxing @Studio');
    expect(result.text, '19:00 boxing @Studio');
    expect(result.weekday, DateTime.tuesday);
    expect(result.zone, isNull);
    expect(result.error, isNull);
    final quoted = readCalendarEntryTiming('"Every Tuesday @UTC" 18:00');
    expect(quoted.text, '"Every Tuesday @UTC" 18:00');
    expect(quoted.weekday, isNull);
    expect(quoted.zone, isNull);
  });

  test(
    'weekly timing can follow the title and keep the complete clock suffix',
    () {
      final result = readCalendarEntryTiming(
        'Team meeting every Tuesday from 7 p.m. to 8 p.m. @UTC',
      );
      expect(result.weekday, DateTime.tuesday);
      expect(result.text, 'Team meeting from 7 p.m. to 8 p.m.');
      expect(result.postfixSchedule, 'from 7 p.m. to 8 p.m.');
      expect(result.zone?.id, 'UTC');
      expect(result.error, isNull);
      final quoted = readCalendarEntryTiming(
        'Read “every honour Tuesday at 7pm” 19:00–20:00',
      );
      expect(quoted.weekday, isNull);
      expect(quoted.postfixSchedule, isNull);
      expect(quoted.error, isNull);
    },
  );

  test(
    'rejects incomplete, unsupported, and uncertain recurrence requests',
    () {
      for (final input in [
        'every',
        'every second Tuesday 19:00 boxing',
        'every Tuesday and Thursday 19:00 boxing',
        'every Tuesday, Friday 19:00 boxing',
        'team meeting every other Tuesday from 7 p.m. to 8 p.m.',
        'team meeting every honour Tuesday from 7 p.m. to 8 p.m.',
        'team meeting every Tuesday and Friday at 7pm',
        'every Monday class every Tuesday at 7pm',
      ]) {
        final result = readCalendarEntryTiming(input);
        expect(result.error, isNotNull, reason: input);
        expect(result.weekday, isNull, reason: input);
      }
    },
  );

  test('a long quoted title leaves only the external weekday in the rule', () {
    final literals = List.filled(700, '"every Tuesday"').join(' ');
    final quoted = readCalendarEntryTiming('$literals talk 19:00–20:00');
    expect(quoted.weekday, isNull);
    expect(quoted.error, isNull);
    final repeated = readCalendarEntryTiming(
      '$literals talk every Thursday at 7pm',
    );
    expect(repeated.weekday, DateTime.thursday);
    expect(repeated.text, '$literals talk at 7pm');
    expect(repeated.error, isNull);
  });

  test(
    'recognizes explicit zone IDs and preserves email and location text',
    () {
      final zones = readCalendarEntryTiming(
        '@UTC 19:00 mail test@example.com location: Studio',
      );
      expect(zones.text, '19:00 mail test@example.com location: Studio');
      expect(zones.zone?.id, 'UTC');
      expect(zones.error, isNull);
      expect(zones.zone?.instantsAt(DateTime.utc(2026, 6, 30, 19)), [
        DateTime.utc(2026, 6, 30, 19),
      ]);
      final named = readCalendarEntryTiming('19:00 Boxing @America/New_York');
      expect(named.text, '19:00 Boxing');
      expect(named.zone?.id, 'America/New_York');
      expect(named.zone?.instantsAt(DateTime.utc(2026, 6, 30, 19)), [
        DateTime.utc(2026, 6, 30, 23),
      ]);
      for (final invalid in [
        '19:00 class @Europe/Nowhere',
        '19:00 class @UTC+5',
        '19:00 class @CST',
        '19:00 class @UTC @Europe/London',
      ]) {
        expect(
          readCalendarEntryTiming(invalid).error,
          isNotNull,
          reason: invalid,
        );
      }
      expect(readCalendarEntryTiming('19:00 class @Studio').zone, isNull);
    },
  );

  test(
    'the first week uses the named civil date and rolls past times forward',
    () {
      final zone = readCalendarEntryTiming('@America/New_York').zone!;
      final now = DateTime.utc(2026, 11, 10, 0, 30);
      DateTime next(int? minute) => firstCalendarWeekday(
        weekday: DateTime.monday,
        now: now,
        minute: minute,
        zone: zone,
      );
      expect(next(null), DateTime.utc(2026, 11, 9));
      expect(next(18 * 60), DateTime.utc(2026, 11, 16));
      expect(next(20 * 60), DateTime.utc(2026, 11, 9));
      expect(next(19 * 60 + 30), DateTime.utc(2026, 11, 9));
    },
  );

  test('strict clocks identify gaps and both rollback instants', () {
    final eastern = readCalendarEntryTiming('@America/New_York').zone!;
    expect(eastern.instantsAt(DateTime.utc(2026, 3, 8, 2, 30)), isEmpty);
    expect(eastern.instantsAt(DateTime.utc(2026, 11, 1, 1, 30)), [
      DateTime.utc(2026, 11, 1, 5, 30),
      DateTime.utc(2026, 11, 1, 6, 30),
    ]);
    DateTime firstAt(DateTime now) => firstCalendarWeekday(
      weekday: DateTime.sunday,
      now: now,
      minute: 90,
      zone: eastern,
    );
    expect(
      firstAt(DateTime.utc(2026, 11, 1, 5, 45)),
      DateTime.utc(2026, 11, 1),
    );
    expect(
      firstAt(DateTime.utc(2026, 11, 1, 6, 45)),
      DateTime.utc(2026, 11, 8),
    );

    final island = readCalendarEntryTiming('@Australia/Lord_Howe').zone!;
    expect(island.instantsAt(DateTime.utc(2026, 10, 4, 2, 15)), isEmpty);
    expect(island.instantsAt(DateTime.utc(2026, 4, 5, 1, 45)), [
      DateTime.utc(2026, 4, 4, 14, 45),
      DateTime.utc(2026, 4, 4, 15, 15),
    ]);
  });
}
