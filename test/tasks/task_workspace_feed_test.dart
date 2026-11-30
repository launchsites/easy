import 'package:easy/task_model.dart';
import 'package:easy/tasks/recurring_task.dart';
import 'package:easy/tasks/task_workspace_feed.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final first = DateTime(2026, 11, 24);
  const plain = TaskItem(id: 'plain', title: 'Independent', category: 'work');
  const repeating = TaskItem(
    id: 'repeat',
    title: 'Send the report',
    category: '',
    estimatedMinutes: 20,
  );
  final originals = [plain, repeating];

  RecurringTaskSeries daily() => RecurringTaskSeries(
    id: repeating.id,
    task: repeating,
    startDate: first,
    rule: InternalRecurrenceRule(frequency: InternalRecurrenceFrequency.daily),
  );

  test('uses one template with bounded independent occurrence rows', () {
    final series = daily();
    final feed = TaskWorkspaceFeed(readTaskSeries([series.toJson()]));
    final today = DateTime(2026, 11, 26);
    final visible = feed.workspaceTasks(originals, today);
    expect(visible.length, 16);
    expect(feed.workspaceTasks(originals, today), same(visible));
    expect(visible.where((task) => task.id == repeating.id), isEmpty);
    expect(visible.first, same(plain));
    expect(visible[1].date, today);
    expect(visible[1].category, isEmpty);
    expect(feed.planningTasks(originals, today), [plain, sameTask(visible[1])]);
    expect(feed.reviewTasks(originals, first).last.date, first);

    final done = series.complete(
      series.occurrences(windowStart: first, windowEnd: today).first,
      at: DateTime.utc(2026, 11, 24, 19),
    );
    final later = TaskWorkspaceFeed(readTaskSeries([done.toJson()]));
    expect(
      later.workspaceTasks(originals, today)[1].completedAt,
      DateTime.utc(2026, 11, 24, 19),
    );
    expect(later.insightTasks(originals).last.done, isTrue);
    expect(later.planningTasks(originals, first), [plain]);
  });

  test(
    'rejects duplicate durable series and protects a colliding standalone ID',
    () {
      final series = daily();
      final encoded = series.toJson();
      expect(() => readTaskSeries([encoded, encoded]), throwsFormatException);
      final expected = series
          .occurrences(windowStart: first, windowEnd: DateTime(2026, 11, 25))
          .single;
      final collision = TaskItem(
        id: expected.id,
        title: 'Already occupied',
        category: 'work',
      );
      final records = [...originals, collision];
      final feed = TaskWorkspaceFeed([series]);
      expect(feed.planningTasks(records, first), [plain, collision]);
      expect(feed.row(collision.id, records, first, sourceDate: first), isNull);
    },
  );

  test('rule edits can move civil fields across daylight saving', () {
    final series = RecurringTaskSeries(
      id: 'london',
      task: TaskItem(
        id: 'london',
        title: 'Check the file',
        category: 'work',
        date: DateTime(2026, 3, 27),
        earliestStart: DateTime.utc(2026, 3, 27, 9),
        dueAt: DateTime.utc(2026, 3, 27, 15),
      ),
      startDate: DateTime(2026, 3, 27),
      timeZoneId: 'Europe/London',
      rule: InternalRecurrenceRule(
        frequency: InternalRecurrenceFrequency.daily,
      ),
    );
    final first = series
        .occurrences(
          windowStart: DateTime(2026, 3, 27),
          windowEnd: DateTime(2026, 3, 28),
        )
        .single;
    final shifted = series.fieldsForDate(first, DateTime(2026, 3, 30));
    expect(shifted.earliestStart?.toUtc(), DateTime.utc(2026, 3, 30, 8));
    expect(shifted.dueAt?.toUtc(), DateTime.utc(2026, 3, 30, 14));
    expect(shifted.date, DateTime(2026, 3, 30));
  });

  test('selected day matches a shifted deadline and an older completion', () {
    final dueDay = DateTime(first.year, first.month, first.day + 3);
    final completionDay = DateTime(2027, 2, 1);
    final template = TaskItem(
      id: repeating.id,
      title: repeating.title,
      category: repeating.category,
      date: first,
      dueAt: DateTime(dueDay.year, dueDay.month, dueDay.day, 13).toUtc(),
    );
    final encoded = RecurringTaskSeries(
      id: repeating.id,
      task: template,
      startDate: first,
      rule: InternalRecurrenceRule(
        frequency: InternalRecurrenceFrequency.daily,
        count: 1,
      ),
    );
    final base = encoded
        .occurrences(
          windowStart: first,
          windowEnd: DateTime(first.year, first.month, first.day + 1),
        )
        .single;
    final pending = TaskWorkspaceFeed([encoded]);
    expect(pending.tasksForDay(originals, first), isEmpty);
    final due = pending.tasksForDay(originals, dueDay);
    expect(due.single.id, base.id);
    expect(pending.tasksForDay(originals, dueDay), same(due));

    final recorded = encoded.complete(
      base,
      at: DateTime(
        completionDay.year,
        completionDay.month,
        completionDay.day,
        7,
      ).toUtc(),
    );
    final feed = TaskWorkspaceFeed(readTaskSeries([recorded.toJson()]));
    expect(feed.workspaceTasks(originals, completionDay), [plain]);
    expect(feed.tasksForDay(originals, dueDay).single.id, base.id);
    final history = feed.tasksForDay(originals, completionDay);
    expect(history.single.id, base.id);
    expect(history.single.done, isTrue);
    expect(
      feed.row(base.id, originals, completionDay, taskDay: completionDay)?.task,
      same(history.single),
    );
    final collision = TaskItem(
      id: base.id,
      title: 'Standalone record',
      category: 'work',
    );
    expect(feed.tasksForDay([...originals, collision], completionDay), isEmpty);
  });
}

Matcher sameTask(TaskItem task) => isA<TaskItem>()
    .having((other) => other.id, 'id', task.id)
    .having((other) => other.date, 'date', task.date);
