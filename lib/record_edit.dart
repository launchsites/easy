import 'dart:convert';

class RecordEditResult<C extends Object> {
  const RecordEditResult.saved() : message = null, conflict = null;

  const RecordEditResult.failed(this.message) : conflict = null;

  const RecordEditResult.conflict(this.conflict)
    : message =
          'Some fields changed in another window. Your edits are still here.';

  final String? message;
  final C? conflict;
}

/// Applies only values changed by the editor. A conflicting group may replace
/// the saved value when it still matches what the user reviewed.
class RecordFieldEdit<F extends Enum> {
  RecordFieldEdit({
    required Map<F, List<String>> fields,
    required Map<String, Object?> original,
    required Map<String, Object?> changes,
    required Map<String, Object?> saved,
    required this._draft,
    Map<String, Object?>? reviewed,
    Iterable<F> reviewedFields = const [],
  }) {
    for (final entry in fields.entries) {
      final keys = entry.value;
      final before = _value(keys, original);
      final yours = _value(keys, changes);
      final newest = _value(keys, saved);
      if (before == yours || yours == newest) continue;
      final confirmed =
          reviewed != null &&
          reviewedFields.contains(entry.key) &&
          _value(keys, reviewed) == newest;
      if (newest != before && !confirmed) {
        _conflicts.add(entry.key);
      } else {
        _changes.addAll(keys);
      }
    }
  }

  final Map<String, Object?> _draft;
  final _changes = <String>[];
  final _conflicts = <F>[];

  bool get hasChanges => _changes.isNotEmpty;
  List<F> get conflicts => List.unmodifiable(_conflicts);

  Map<String, Object?> apply(Map<String, Object?> saved) {
    if (_conflicts.isNotEmpty) throw StateError('Review the new values first.');
    final result = Map<String, Object?>.of(saved);
    for (final key in _changes) {
      if (_draft.containsKey(key)) {
        result[key] = _draft[key];
      } else {
        result.remove(key);
      }
    }
    return result;
  }

  static String _value(List<String> keys, Map<String, Object?> values) =>
      jsonEncode([for (final key in keys) values[key]]);
}
