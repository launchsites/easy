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
    'rejects incomplete, unsupported, and misplaced recurrence requests',
    () {
      for (final input in [
        'every',
        'every second Tuesday 19:00 boxing',
        'every Tuesday and Thursday 19:00 boxing',
        'every Tuesday, Friday 19:00 boxing',
        'boxing every Tuesday 19:00',
      ]) {
        final result = readCalendarEntryTiming(input);
        expect(result.error, isNotNull, reason: input);
        expect(result.weekday, isNull, reason: input);
      }
    },
  );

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
