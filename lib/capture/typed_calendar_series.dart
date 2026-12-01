import '../calendar_page.dart';
import '../calendar_sources/ics_calendar.dart';
import '../calendar_sources/internal_recurrence.dart';
import 'calendar_entry_timing.dart';

/// A reviewed addition stores a single recurrence rule and its original event
/// together. Keeping the original also supports removing the repeat later.
final class TypedCalendarSeries {
  TypedCalendarSeries({
    required this.original,
    required int weekday,
    CalendarEntryZone? zone,
  }) : series = _buildSeries(original, weekday, zone);

  final CalendarEvent original;
  final InternalRecurringEvent series;
}

InternalRecurringEvent _buildSeries(
  CalendarEvent original,
  int weekday,
  CalendarEntryZone? zone,
) {
  IcsDateTime clock(DateTime instant) {
    if (original.allDay) return IcsDateTime.date(instant);
    if (zone == null) return IcsDateTime.floating(instant.toLocal());
    if (zone.id == 'UTC') return IcsDateTime.utc(instant);
    return IcsDateTime.zoned(zone.wallAt(instant), zone.id);
  }

  final start = clock(original.start);
  if (start.components.weekday != weekday) {
    throw ArgumentError('The first event must be on its repeating weekday.');
  }
  return InternalRecurringEvent(
    id: original.id,
    event: InternalEventDraft(
      title: original.title,
      start: start,
      end: clock(original.end),
      category: original.category,
      location: original.location,
      description: original.description,
    ),
    rule: InternalRecurrenceRule(
      frequency: InternalRecurrenceFrequency.weekly,
      weekdays: [weekday],
    ),
  );
}
