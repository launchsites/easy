import '../record_edit.dart';
import '../task_model.dart';
import '../workspace_data.dart' show workspaceTaskJson;

enum TaskEditField {
  title('Title', ['title']),
  notes('Task notes', ['notes']),
  category('Category', ['category']),
  deadline('Deadline', ['date', 'dueAt']),
  start('Earliest start', ['earliestStart']),
  priority('Priority', ['priority']),
  duration('Estimated duration', ['estimatedMinutes']),
  split('Split across blocks', ['allowSplit', 'minimumChunkMinutes']),
  parent('Parent task', ['parentId']),
  prerequisites('Prerequisites', ['prerequisiteIds']),
  hold('Planning hold', ['schedulingHold']);

  const TaskEditField(this.label, this._keys);

  final String label;
  final List<String> _keys;
}

class TaskEditConflict {
  TaskEditConflict(
    this.saved,
    Iterable<TaskEditField> fields, {
    Map<String, String> relatedTitles = const {},
  }) : fields = List.unmodifiable(fields),
       relatedTitles = Map.unmodifiable(relatedTitles);

  final TaskItem saved;
  final List<TaskEditField> fields;
  final Map<String, String> relatedTitles;
}

typedef TaskEditResult = RecordEditResult<TaskEditConflict>;

typedef SaveTaskEdit = Future<TaskEditResult> Function(
  TaskItem draft,
  TaskEditConflict? reviewed,
);

/// A patch describes only edits made in this editor. Completion and other
/// record metadata are carried by the current durable record.
class TaskEditPatch extends RecordFieldEdit<TaskEditField> {
  TaskEditPatch({
    required TaskItem original,
    required TaskItem draft,
    required TaskItem saved,
    TaskEditConflict? reviewed,
  }) : super(
         fields: {for (final field in TaskEditField.values) field: field._keys},
         original: _comparisonFields(original),
         changes: _comparisonFields(draft),
         saved: _comparisonFields(saved),
         draft: workspaceTaskJson(draft),
         reviewed: reviewed?.saved.id == saved.id
             ? _comparisonFields(reviewed!.saved)
             : null,
         reviewedFields: reviewed?.fields ?? const [],
       );

  static Map<String, Object?> _comparisonFields(TaskItem task) {
    final day = task.date;
    return {
      ...workspaceTaskJson(task),
      'date': day == null
          ? null
          : DateTime.utc(day.year, day.month, day.day).toIso8601String(),
      'earliestStart': task.earliestStart?.toUtc().toIso8601String(),
    };
  }
}
