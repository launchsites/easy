import 'calendar_page.dart';
import 'record_edit.dart';
import 'workspace_data.dart' show workspaceEventJson;

enum CalendarEditField {
  title('Title', ['title']),
  timing('Dates and times', ['allDay', 'start', 'end']),
  category('Category', ['category']),
  location('Location', ['location', 'savedPlaceId']);

  const CalendarEditField(this.label, this._keys);

  final String label;
  final List<String> _keys;
}

class CalendarEditConflict {
  CalendarEditConflict(this.saved, Iterable<CalendarEditField> fields)
    : fields = List.unmodifiable(fields);

  final CalendarEvent saved;
  final List<CalendarEditField> fields;
}

typedef CalendarEditResult = RecordEditResult<CalendarEditConflict>;

typedef SaveCalendarEdit = Future<CalendarEditResult> Function(
  CalendarEvent draft,
  CalendarEditConflict? reviewed,
);

/// Compares only editable values. A timing edit applies the entire range in
/// one operation, including the all-day flag and the exact timed instants.
class CalendarEditPatch extends RecordFieldEdit<CalendarEditField> {
  CalendarEditPatch({
    required CalendarEvent original,
    required CalendarEvent draft,
    required CalendarEvent saved,
    CalendarEditConflict? reviewed,
  }) : super(
         fields: {
           for (final field in CalendarEditField.values) field: field._keys,
         },
         original: _comparisonFields(original),
         changes: _comparisonFields(draft),
         saved: _comparisonFields(saved),
         draft: workspaceEventJson(draft),
         reviewed: reviewed?.saved.id == saved.id
             ? _comparisonFields(reviewed!.saved)
             : null,
         reviewedFields: reviewed?.fields ?? const [],
       );

  static Map<String, Object?> _comparisonFields(CalendarEvent event) => {
    ...workspaceEventJson(event),
    if (event.allDay) ...{
      'start': _civilDay(event.start),
      'end': _civilDay(event.end),
    },
  };

  static String _civilDay(DateTime day) =>
      DateTime.utc(day.year, day.month, day.day).toIso8601String();
}
