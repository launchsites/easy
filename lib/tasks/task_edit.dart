import 'dart:convert';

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

class TaskEditResult {
  const TaskEditResult.saved() : message = null, conflict = null;

  const TaskEditResult.failed(this.message) : conflict = null;

  const TaskEditResult.conflict(this.conflict)
    : message =
          'Some fields changed in another window. Your edits are still here.';

  final String? message;
  final TaskEditConflict? conflict;
}

typedef SaveTaskEdit = Future<TaskEditResult> Function(
  TaskItem draft,
  TaskEditConflict? reviewed,
);

/// A patch describes only edits made in this editor. Completion and other
/// record metadata are carried by the current durable record.
class TaskEditPatch {
  TaskEditPatch({
    required TaskItem original,
    required TaskItem draft,
    required TaskItem saved,
    TaskEditConflict? reviewed,
  }) : _draft = workspaceTaskJson(draft) {
    final base = _comparisonFields(original);
    final changed = _comparisonFields(draft);
    final current = _comparisonFields(saved);
    final approved = reviewed == null || reviewed.saved.id != saved.id
        ? null
        : _comparisonFields(reviewed.saved);
    for (final field in TaskEditField.values) {
      final before = _value(field, base);
      final yours = _value(field, changed);
      final newest = _value(field, current);
      if (before == yours || yours == newest) continue;
      final confirmed =
          approved != null &&
          reviewed!.fields.contains(field) &&
          _value(field, approved) == newest;
      if (newest != before && !confirmed) {
        _conflicts.add(field);
      } else {
        _changes.add(field);
      }
    }
  }

  final Map<String, Object?> _draft;
  final _changes = <TaskEditField>[];
  final _conflicts = <TaskEditField>[];

  bool get hasChanges => _changes.isNotEmpty;
  List<TaskEditField> get conflicts => List.unmodifiable(_conflicts);

  Map<String, Object?> apply(Map<String, Object?> current) {
    final result = Map.of(current);
    for (final field in _changes) {
      for (final key in field._keys) {
        if (_draft.containsKey(key)) {
          result[key] = _draft[key];
        } else {
          result.remove(key);
        }
      }
    }
    return result;
  }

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

  static String _value(TaskEditField field, Map<String, Object?> values) =>
      jsonEncode([for (final key in field._keys) values[key]]);
}
