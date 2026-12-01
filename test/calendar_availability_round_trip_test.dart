import 'package:easy/calendar_page.dart';
import 'package:easy/calendar_sources/ics_calendar.dart';
import 'package:easy/calendar_sources/ics_import_export.dart';
import 'package:easy/calendar_sources/ics_workspace.dart';
import 'package:easy/calendar_sources/internal_recurrence.dart';
import 'package:easy/calendar_sources/internal_workspace_feed.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show DateTimeRange;

void main() {
  test('exported standalone events retain free and busy availability', () {
    final calendar = exportIcsRecords([
      IcsExportRecord(
        uid: 'free',
        title: 'Drop-in hours',
        start: DateTime.utc(2026, 11, 5, 16),
        end: DateTime.utc(2026, 11, 5, 17),
        blocksTime: false,
      ),
      IcsExportRecord(
        uid: 'busy',
        title: 'Appointment',
        start: DateTime.utc(2026, 11, 5, 17),
        end: DateTime.utc(2026, 11, 5, 18),
      ),
    ]);
    final file = calendar.encode();
    expect(RegExp(r'TRANSP:TRANSPARENT').allMatches(file), hasLength(1));
    expect(IcsCalendar.parse(file).events.map((event) => event.blocksTime), [
      false,
      true,
    ]);
    final restored = _reimport(
      file,
      DateTime.utc(2026, 11, 5),
      DateTime.utc(2026, 11, 6),
    );
    expect(restored.map((event) => event.blocksTime), [false, true]);
    expect(restored.first.start.toUtc(), DateTime.utc(2026, 11, 5, 16));
  });

  test('a local free event stays free after creating a repeating series', () {
    final day = DateTime(2026, 11, 3);
    final original = CalendarEvent(
      id: 'free-class',
      title: 'Drop-in workshop',
      start: DateTime(2026, 11, 3, 15),
      end: DateTime(2026, 11, 3, 16),
      category: 'work',
      blocksTime: false,
    );
    final master = InternalRecurringEvent(
      id: original.id,
      event: adaptSeriesDraft(original),
      rule: InternalRecurrenceRule(
        frequency: InternalRecurrenceFrequency.weekly,
      ),
    );
    final records = [master.toJson()];
    final stored = readInternalSeries(records).single;
    final instances = expandInternalWorkspace((
      sources: [stored],
      start: day,
      end: DateTime(2026, 11, 12),
    ));
    expect(instances, hasLength(2));
    expect(instances.map((row) => row.event.blocksTime), [false, false]);
    expect(instances.map((row) => row.event.start.hour), [15, 15]);
    final legacy = stored.event.toJson()..remove('blocksTime');
    expect(InternalEventDraft.fromJson(legacy).blocksTime, isTrue);
  });

  test('a named series and both kinds of detached availability survive DST and import', () {
    final windowStart = DateTime.utc(2026, 3, 1);
    final windowEnd = DateTime.utc(2026, 3, 20);
    final draft = InternalEventDraft.fromDates(
      title: 'Drop-in boxing',
      start: DateTime.utc(2026, 3, 3, 19),
      end: DateTime.utc(2026, 3, 3, 20),
      category: 'fitness',
      timeZoneId: 'America/New_York',
      blocksTime: false,
    );
    final initial = InternalRecurringEvent(
      id: 'weekly-boxing',
      event: draft,
      rule: InternalRecurrenceRule(
        frequency: InternalRecurrenceFrequency.weekly,
        weekdays: [DateTime.tuesday],
      ),
    );
    List<InternalWorkspaceEvent> project(InternalRecurringEvent master) =>
        expandInternalWorkspace((
          sources: [master],
          start: windowStart,
          end: windowEnd,
        ));
    final original = project(initial);
    final second = original[1];
    final reserved = InternalEventDraft(
      title: second.occurrence.event.title,
      start: second.occurrence.event.start,
      end: second.occurrence.event.end,
      category: 'fitness',
    );
    final withBusyFuture = initial.edit(
      second.occurrence,
      scope: InternalOccurrenceScope.future,
      event: reserved,
    );
    final splitFile = IcsCalendar(events: withBusyFuture.toIcsEvents())
        .encode();
    expect(
      _reimport(
        splitFile,
        windowStart,
        windowEnd,
      ).map((event) => event.blocksTime),
      [false, true, true],
    );
    final withBusy = initial.edit(
      second.occurrence,
      scope: InternalOccurrenceScope.one,
      event: reserved,
    );
    final third = project(withBusy)[2];
    final moved = third.event.withTiming(
      DateTimeRange(
        start: third.event.start.add(const Duration(hours: 1)),
        end: third.event.end.add(const Duration(hours: 1)),
      ),
    );
    final withMoves = withBusy.edit(
      third.occurrence,
      scope: InternalOccurrenceScope.one,
      event: adaptSeriesDraft(moved, original: third),
    );
    final stored = readInternalSeries([withMoves.toJson()]).single;
    expect(project(stored).map((row) => row.event.blocksTime), [
      false,
      true,
      false,
    ]);
    final file = IcsCalendar(events: stored.toIcsEvents()).encode();
    expect(RegExp(r'TRANSP:TRANSPARENT').allMatches(file), hasLength(2));
    final restored = _reimport(file, windowStart, windowEnd);
    expect(restored.map((event) => event.blocksTime), [false, true, false]);
    expect(restored.map((event) => event.start.toUtc()), [
      DateTime.utc(2026, 3, 4),
      DateTime.utc(2026, 3, 10, 23),
      DateTime.utc(2026, 3, 18),
    ]);
  });
}

List<CalendarEvent> _reimport(String file, DateTime start, DateTime end) =>
    expandWorkspaceIcs((
      calendars: [
        WorkspaceIcsCalendar(id: 'fixture', name: 'Fixture', document: file),
      ],
      start: start,
      end: end,
    )).map((row) => row.event).toList();
