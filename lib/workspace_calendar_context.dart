part of 'main.dart';

// Expand either side of the desktop shell only when the space left for the
// calendar can still fit its week timeline.
const _expandedDesktopRailAt = 1040.0;
const _desktopCalendarContextAt = 1360.0;
const _desktopCalendarContextWidth = 270.0;

class _CalendarDayTasks extends StatefulWidget {
  const _CalendarDayTasks({
    required this.date,
    required this.tasks,
    required this.onAdd,
    required this.onOpen,
    required this.onToggle,
  });

  final DateTime date;
  final Iterable<TaskItem> tasks;
  final VoidCallback onAdd;
  final ValueChanged<TaskItem> onOpen;
  final ValueChanged<TaskItem> onToggle;

  @override
  State<_CalendarDayTasks> createState() => _CalendarDayTasksState();
}

class _CalendarDayTasksState extends State<_CalendarDayTasks> {
  late List<TaskItem> _tasks = _orderedTasks();

  List<TaskItem> _orderedTasks() {
    final open = <TaskItem>[];
    final completed = <TaskItem>[];
    for (final task in widget.tasks) {
      (task.done ? completed : open).add(task);
    }
    return [...open, ...completed];
  }

  @override
  void didUpdateWidget(covariant _CalendarDayTasks oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.date != oldWidget.date || widget.tasks != oldWidget.tasks) {
      _tasks = _orderedTasks();
    }
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatMediumDate(widget.date);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(17, 19, 13, 15),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Semantics(
                  container: true,
                  header: true,
                  label: 'Day plan, $date',
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Day plan', style: sectionHeadingStyle),
                      const SizedBox(height: 4),
                      Text(date, style: contentMetadataStyle),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Add task for this day',
                onPressed: widget.onAdd,
                style: IconButton.styleFrom(
                  backgroundColor: softAccent,
                  foregroundColor: accent,
                ),
                icon: const Icon(Icons.add_rounded, size: 20),
              ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: ListView.builder(
            key: ValueKey(widget.date),
            padding: const EdgeInsetsDirectional.fromSTEB(12, 11, 12, 18),
            itemCount: _tasks.isEmpty ? 1 : _tasks.length,
            itemBuilder: (context, index) {
              if (_tasks.isEmpty) {
                return const Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(6, 4, 6, 0),
                  child: Text('No tasks due.', style: contentMetadataStyle),
                );
              }
              final task = _tasks[index];
              return Padding(
                key: ValueKey(task.id),
                padding: const EdgeInsets.only(bottom: 5),
                child: _DayPlanRow(
                  task: task,
                  onOpen: () => widget.onOpen(task),
                  onToggle: () => widget.onToggle(task),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DayPlanRow extends StatelessWidget {
  const _DayPlanRow({
    required this.task,
    required this.onOpen,
    required this.onToggle,
  });

  final TaskItem task;
  final VoidCallback onOpen;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final due = task.dueAt?.toLocal();
    final time = due == null
        ? null
        : MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay.fromDateTime(due),
            alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
          );
    final category = WorkspaceCategoryPalette.labelFor(context, task.category);
    final details = [?time, if (category.isNotEmpty) category];
    const radius = BorderRadius.all(Radius.circular(10));
    return Material(
      color: raisedPaper,
      borderRadius: radius,
      child: Row(
        children: [
          Checkbox(
            value: task.done,
            semanticLabel: task.done
                ? 'Reopen ${task.title}'
                : 'Complete ${task.title}',
            fillColor: task.done ? const WidgetStatePropertyAll(muted) : null,
            onChanged: (_) => onToggle(),
          ),
          Expanded(
            child: InkWell(
              onTap: onOpen,
              borderRadius: radius,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(1, 9, 9, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      style: contentTitleStyle.copyWith(
                        color: task.done ? muted : ink,
                        fontSize: 14,
                        decoration: task.done
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    if (details.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(details.join(' · '), style: contentMetadataStyle),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
