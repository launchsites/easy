import '../task_model.dart';

extension TaskDay on TaskItem {
  /// Deadlines are instants, while the preferred date is a civil day.
  DateTime? get effectiveDueDate => dueAt?.toLocal() ?? date;

  bool isOnDay(DateTime day, {DateTime? fallbackDueDate}) =>
      sameTaskDay(effectiveDueDate ?? fallbackDueDate, day) ||
      (done && sameTaskDay(completedAt?.toLocal(), day));
}

bool sameTaskDay(DateTime? date, DateTime day) =>
    date != null &&
    date.year == day.year &&
    date.month == day.month &&
    date.day == day.day;
