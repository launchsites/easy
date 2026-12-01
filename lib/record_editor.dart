import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'calendar_event_edit.dart';
import 'calendar_page.dart';
import 'categories/category_palette.dart';
import 'list_pages.dart';
import 'notes/note_drafts.dart';
import 'notes/note_preview.dart';
import 'record_edit.dart';
import 'tasks/task_edit.dart';
import 'ui_theme.dart' show accent, ink, line, muted, paper, raisedPaper;
import 'workspace_data.dart' show spaceName;

enum RecordKind { task, event, note }

class RecordEditor extends StatefulWidget {
  const RecordEditor({
    required this.date,
    required this.kind,
    this.event,
    this.task,
    this.note,
    this.initialTaskDate,
    this.initialEventRange,
    this.initialCategory,
    this.taskItems = const [],
    this.noteTargets = const [],
    this.initialTaskParentId,
    this.notePropertiesOnly = false,
    this.notePersistence,
    this.saveTaskEdit,
    this.saveCalendarEdit,
    super.key,
  }) : assert(!notePropertiesOnly || (kind == RecordKind.note && note != null)),
       assert(
         notePersistence == null || (kind == RecordKind.note && note != null),
       ),
       assert(saveTaskEdit == null || kind == RecordKind.task),
       assert(
         saveCalendarEdit == null ||
             (kind == RecordKind.event && event != null),
       );

  final DateTime date;
  final RecordKind kind;
  final CalendarEvent? event;
  final TaskItem? task;
  final NoteItem? note;
  final DateTime? initialTaskDate;
  final DateTimeRange? initialEventRange;
  final String? initialCategory;
  final List<TaskItem> taskItems;
  final List<NoteTarget> noteTargets;
  final String? initialTaskParentId;
  final bool notePropertiesOnly;
  final NoteEditPersistence? notePersistence;
  final SaveTaskEdit? saveTaskEdit;
  final SaveCalendarEdit? saveCalendarEdit;

  @override
  State<RecordEditor> createState() => _RecordEditorState();
}

class _RecordEditorState extends State<RecordEditor> {
  static const _wash = Color(0xFFF1F1EB);

  final _form = GlobalKey<FormState>();
  final _titleFocus = FocusNode();
  final _eventErrorKey = GlobalKey();
  final _taskErrorKey = GlobalKey();
  late final TextEditingController _title;
  late final TextEditingController _location;
  late final TextEditingController _body;
  late final TextEditingController _noteFolder;
  late final TextEditingController _noteTagText;
  late final TextEditingController _taskNotes;
  late final TextEditingController _estimate;
  late final TextEditingController _minimumChunk;
  late final String _taskId;
  late List<String> _prerequisiteIds;
  late final List<NoteLink> _noteLinks;
  late bool _notePinned;
  bool _previewNote = false;
  bool _showNoteDetails = false;
  var _noteSaving = false;
  var _noteCheckpointPending = false;
  var _noteCheckpointFailed = false;
  var _noteCheckpointTicket = 0;
  NoteEditSaveResult? _noteSaveError;
  var _recordSaving = false;
  var _recordReviewing = false;
  RecordEditResult<Object>? _recordSaveOutcome;
  late bool _allowSplit;
  late RecordKind _kind;
  late String _category;
  late DateTime _startDate;
  late DateTime _endDate;
  late final (DateTime, DateTime)? _initialAllDayDays;
  late TimeOfDay _startTime;
  late TimeOfDay _endTime;
  DateTime? _exactStart;
  DateTime? _exactEnd;
  late bool _allDay;
  DateTime? _dueDate;
  DateTime? _dueAt;
  String? _eventError;
  String? _taskParentId;
  TaskPriority? _priority;
  DateTime? _earliestStart;
  TaskSchedulingHold? _schedulingHold;
  String? _taskError;
  bool _showTaskDetails = false;

  bool get _editing =>
      widget.event != null || widget.task != null || widget.note != null;
  bool get _saving => _noteSaving || _recordSaving;

  @override
  void initState() {
    super.initState();
    final event = widget.event;
    final task = widget.task;
    final note = widget.note;
    _kind = widget.kind;
    _title = TextEditingController(
      text: event?.title ?? task?.title ?? note?.title,
    );
    _location = TextEditingController(text: event?.location);
    _body = TextEditingController(text: note?.body);
    _noteFolder = TextEditingController(text: note?.folder);
    _noteTagText = TextEditingController(text: note?.tags.join(', '));
    _noteLinks = [...?note?.links];
    _notePinned = note?.pinned ?? false;
    _estimate = TextEditingController(text: task?.estimatedMinutes?.toString());
    _minimumChunk = TextEditingController(
      text: (task?.minimumChunkMinutes ?? defaultTaskChunkMinutes).toString(),
    );
    _taskNotes = TextEditingController(text: task?.notes);
    _taskId =
        task?.id ??
        (widget.saveTaskEdit == null
            ? DateTime.now().microsecondsSinceEpoch.toString()
            : _newTaskId());
    _taskParentId = task == null ? widget.initialTaskParentId : task.parentId;
    _priority = task?.priority;
    _earliestStart = task?.earliestStart?.toLocal();
    _prerequisiteIds = [...?task?.prerequisiteIds];
    _allowSplit = task?.allowSplit ?? false;
    _dueAt = task?.dueAt?.toLocal();
    _schedulingHold = task?.schedulingHold;
    _showTaskDetails =
        _taskParentId != null ||
        _priority != null ||
        _earliestStart != null ||
        _dueAt != null ||
        _schedulingHold != null ||
        _allowSplit ||
        _prerequisiteIds.isNotEmpty ||
        _estimate.text.isNotEmpty ||
        _taskNotes.text.isNotEmpty;
    _category =
        event?.category ??
        task?.category ??
        note?.category ??
        widget.initialCategory ??
        (_kind == RecordKind.note ? '' : 'personal');
    _dueDate = _dueAt == null
        ? task == null
              ? widget.initialTaskDate
              : task.date
        : DateUtils.dateOnly(_dueAt!);
    _allDay = event?.allDay ?? false;

    final now = DateTime.now();
    final day = DateUtils.dateOnly(widget.date);
    final defaultHour = DateUtils.isSameDay(now, day) && now.hour < 23
        ? now.hour + 1
        : 9;
    final defaultStart = DateTime(day.year, day.month, day.day, defaultHour);
    if (event != null && !_allDay) {
      _exactStart = event.start.toLocal();
      _exactEnd = event.end.toLocal();
    } else if (widget.initialEventRange case final range?) {
      _exactStart = range.start.toLocal();
      _exactEnd = range.end.toLocal();
    }
    final start = _exactStart ?? event?.start ?? defaultStart;
    final end =
        _exactEnd ?? event?.end ?? defaultStart.add(const Duration(hours: 1));
    _startDate = DateUtils.dateOnly(start);
    _endDate = _displayEndDate(start, end, allDay: _allDay);
    _initialAllDayDays = _allDay ? (_startDate, _endDate) : null;
    _startTime = _allDay
        ? const TimeOfDay(hour: 9, minute: 0)
        : TimeOfDay.fromDateTime(start);
    _endTime = _allDay
        ? const TimeOfDay(hour: 10, minute: 0)
        : TimeOfDay.fromDateTime(end);
  }

  String _newTaskId() {
    final random = Random.secure();
    final suffix = List.generate(
      12,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return 'task-$suffix';
  }

  @override
  void dispose() {
    _titleFocus.dispose();
    _title.dispose();
    _location.dispose();
    _body.dispose();
    _noteFolder.dispose();
    _noteTagText.dispose();
    _estimate.dispose();
    _taskNotes.dispose();
    _minimumChunk.dispose();
    super.dispose();
  }

  DateTime _shiftDay(DateTime day, int offset) =>
      DateTime(day.year, day.month, day.day + offset);

  DateTime _displayEndDate(
    DateTime start,
    DateTime end, {
    required bool allDay,
  }) {
    final day = DateUtils.dateOnly(end);
    return allDay && end.isAfter(start) && end == day
        ? _shiftDay(day, -1)
        : day;
  }

  DateTime _combine(DateTime day, TimeOfDay time) =>
      DateTime(day.year, day.month, day.day, time.hour, time.minute);

  // A selected wall minute cannot encode seconds or tell the repeated hours apart.
  DateTime get _start => _exactStart ?? _combine(_startDate, _startTime);
  DateTime get _end => _exactEnd ?? _combine(_endDate, _endTime);

  void _showEventError(String message) {
    setState(() => _eventError = message);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final errorContext = _eventErrorKey.currentContext;
      if (errorContext != null) Scrollable.ensureVisible(errorContext);
    });
  }

  Future<DateTime?> _pickDate(DateTime date, String label) => showDatePicker(
    context: context,
    initialDate: date,
    firstDate: DateTime(date.year < 1900 ? date.year : 1900),
    lastDate: DateTime(date.year > 2200 ? date.year : 2200, 12, 31),
    helpText: label,
  );

  Future<void> _changeStartDate() async {
    final date = await _pickDate(_startDate, 'Choose start date');
    if (!mounted || date == null || date == _startDate) return;
    final daySpan = DateTime.utc(_endDate.year, _endDate.month, _endDate.day)
        .difference(
          DateTime.utc(_startDate.year, _startDate.month, _startDate.day),
        )
        .inDays;
    setState(() {
      _startDate = date;
      _endDate = _shiftDay(date, daySpan);
      _exactStart = _exactEnd = null;
      _eventError = null;
    });
  }

  Future<void> _changeEndDate() async {
    final date = await _pickDate(_endDate, 'Choose end date');
    if (!mounted || date == null || date == _endDate) return;
    setState(() {
      _endDate = date;
      _exactEnd = null;
      _eventError = null;
    });
  }

  Future<void> _changeStartTime() async {
    final time = await showTimePicker(
      context: context,
      initialTime: _startTime,
      helpText: 'Choose start time',
    );
    if (!mounted || time == null || time == _startTime) return;
    final previousDuration = _end.difference(_start);
    final duration = previousDuration > Duration.zero
        ? previousDuration
        : const Duration(hours: 1);
    setState(() {
      _startTime = time;
      _exactStart = null;
      final end = _start.add(duration);
      _exactEnd = end;
      _endTime = TimeOfDay.fromDateTime(end);
      _endDate = DateUtils.dateOnly(end);
      _eventError = null;
    });
  }

  Future<void> _changeEndTime() async {
    final time = await showTimePicker(
      context: context,
      initialTime: _endTime,
      helpText: 'Choose end time',
    );
    if (!mounted || time == null || time == _endTime) return;
    setState(() {
      _endTime = time;
      _exactEnd = null;
      _eventError = null;
    });
  }

  Future<void> _changeDueDate() async {
    final date = await _pickDate(_dueDate ?? widget.date, 'Choose a due date');
    if (!mounted || date == null) return;
    setState(() {
      _dueDate = date;
      if (_dueAt case final exact?) {
        _dueAt = _combine(date, TimeOfDay.fromDateTime(exact));
      }
      _taskError = null;
    });
  }

  Future<void> _changeDueTime() async {
    final due = _dueDate;
    if (due == null) return;
    final exact = _dueAt;
    final time = await showTimePicker(
      context: context,
      initialTime: exact == null
          ? const TimeOfDay(hour: 17, minute: 0)
          : TimeOfDay.fromDateTime(exact),
      helpText: 'Choose due time',
    );
    if (!mounted || time == null) return;
    setState(() {
      _dueAt = _combine(due, time);
      _taskError = null;
    });
  }

  Future<void> _changeEarliestStart() async {
    final old = _earliestStart;
    final day = await _pickDate(old ?? widget.date, 'Choose earliest date');
    if (!mounted || day == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: old == null ? TimeOfDay.now() : TimeOfDay.fromDateTime(old),
      helpText: 'Choose earliest time',
    );
    if (!mounted || time == null) return;
    setState(() {
      _earliestStart = _combine(day, time);
      _taskError = null;
    });
  }

  Future<void> _changeTaskParent() async {
    final candidates =
        TaskHierarchy(widget.taskItems).eligibleParents(_taskId).toList()..sort(
          (first, second) =>
              first.title.toLowerCase().compareTo(second.title.toLowerCase()),
        );
    final choice = await showDialog<List<String>>(
      context: context,
      builder: (_) => _TaskPicker(
        tasks: candidates,
        initiallySelected: _taskParentId == null ? const [] : [_taskParentId!],
        multiple: false,
      ),
    );
    if (!mounted || choice == null) return;
    setState(() {
      _taskParentId = choice.firstOrNull;
      _taskError = null;
    });
  }

  Future<void> _changePrerequisites() async {
    final candidates =
        TaskDependencyGraph(widget.taskItems)
            .eligiblePrerequisites(_taskId)
            .toList()
          ..sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          );
    final choice = await showDialog<List<String>>(
      context: context,
      builder: (_) => _TaskPicker(
        tasks: candidates,
        initiallySelected: _prerequisiteIds,
        multiple: true,
      ),
    );
    if (!mounted || choice == null) return;
    setState(() {
      _prerequisiteIds = choice;
      _taskError = null;
    });
  }

  Future<void> _changeSchedulingHold() async {
    final change = await showDialog<({TaskSchedulingHold? hold})>(
      context: context,
      builder: (_) => _TaskSchedulingHoldDialog(initial: _schedulingHold),
    );
    if (!mounted || change == null) return;
    setState(() => _schedulingHold = change.hold);
  }

  bool _validateTaskDetails(int? estimatedMinutes, int? minimumChunkMinutes) {
    final parentIssue = _taskParentId == _taskId
        ? TaskParentIssue.cycle
        : widget.taskItems.isEmpty && _taskParentId == widget.task?.parentId
        ? null
        : taskParentIssue(widget.taskItems, _taskId, _taskParentId);
    final due = _dueDate;
    final start = _earliestStart;
    final exact = _dueAt;
    final existingPrerequisites =
        widget.task?.prerequisiteIds ?? const <String>[];
    final prerequisiteIssue = _prerequisiteIds.contains(_taskId)
        ? TaskPrerequisiteIssue.cycle
        : widget.taskItems.isEmpty &&
              _prerequisiteIds.every(existingPrerequisites.contains)
        ? null
        : taskPrerequisiteIssue(widget.taskItems, _taskId, _prerequisiteIds);
    final String? error;
    if (_estimate.text.trim().isNotEmpty &&
        (estimatedMinutes == null || estimatedMinutes < 1)) {
      error = 'Enter an estimated duration in whole minutes.';
    } else if (parentIssue != null) {
      error = parentIssue.message;
    } else if (prerequisiteIssue != null) {
      error = prerequisiteIssue.message;
    } else if (exact != null && start != null && start.isAfter(exact)) {
      error = 'Earliest start must be on or before the due time.';
    } else if (due != null &&
        start != null &&
        DateUtils.dateOnly(start).isAfter(DateUtils.dateOnly(due))) {
      error = 'Earliest start must be on or before the due date.';
    } else {
      error = taskSplitIssue(
        allowSplit: _allowSplit,
        minimumChunkMinutes: minimumChunkMinutes,
        estimatedMinutes: estimatedMinutes,
      );
    }
    if (error == null) return true;

    setState(() {
      _showTaskDetails = true;
      _taskError = error;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final errorContext = _taskErrorKey.currentContext;
      if (errorContext != null) Scrollable.ensureVisible(errorContext);
    });
    return false;
  }

  Future<void> _save({bool asCopy = false, bool reviewChanges = false}) async {
    if (_saving || _recordReviewing) return;
    if (!_form.currentState!.validate()) {
      _titleFocus.requestFocus();
      return;
    }
    final title = _title.text.trim();
    final now = DateTime.now();
    final newId = now.microsecondsSinceEpoch.toString();
    switch (_kind) {
      case RecordKind.task:
        final estimate = int.tryParse(_estimate.text.trim());
        final minimum = int.tryParse(_minimumChunk.text.trim());
        if (!_validateTaskDetails(estimate, minimum)) return;
        final original = widget.task;
        final savedTask = widget.saveTaskEdit == null ? null : original;
        final notes = _taskNotes.text;
        final originalDue = savedTask?.dueAt;
        final sameDue =
            originalDue != null &&
            _dueAt?.isAtSameMomentAs(originalDue) == true &&
            _dueDate == DateUtils.dateOnly(originalDue.toLocal());
        final draft = TaskItem(
          id: _taskId,
          title: savedTask?.title == _title.text ? savedTask!.title : title,
          category: _category,
          date: sameDue ? savedTask!.date : _dueDate,
          done: original?.done ?? false,
          completedAt: original?.completedAt,
          estimatedMinutes: estimate,
          priority: _priority,
          parentId: _taskParentId,
          notes: savedTask?.notes == notes || notes.trim().isNotEmpty
              ? notes
              : null,
          earliestStart: _earliestStart,
          prerequisiteIds: List.unmodifiable(_prerequisiteIds),
          allowSplit: _allowSplit,
          minimumChunkMinutes: minimum != null && minimum > 0
              ? minimum
              : defaultTaskChunkMinutes,
          dueAt: _dueAt,
          schedulingHold: _schedulingHold,
        );
        if (widget.saveTaskEdit case final save?) {
          await _saveReviewedDraft<TaskItem, TaskEditConflict>(
            draft,
            save,
            review: reviewChanges,
            confirm: (conflict) => _reviewRecordChanges([
              for (final field in conflict.fields)
                (
                  field.label,
                  _taskEditValue(conflict.saved, field, conflict),
                  _taskEditValue(draft, field, conflict),
                ),
            ]),
          );
        } else {
          Navigator.of(context).pop(draft);
        }
      case RecordKind.event:
        final start = _allDay
            ? _startDate
            : _exactStart ?? resolveCalendarWallTime(_startDate, _startTime);
        final end = _allDay
            ? _shiftDay(_endDate, 1)
            : _exactEnd ?? resolveCalendarWallTime(_endDate, _endTime);
        if (start == null || end == null) {
          _showEventError(
            'That time falls in a clock change. Choose another time.',
          );
          return;
        }
        if (!end.isAfter(start)) {
          _showEventError(
            _allDay
                ? 'End date must be on or after the start date.'
                : 'End time must be after the start time.',
          );
          return;
        }
        final original = widget.event;
        final savedEvent = widget.saveCalendarEdit == null ? null : original;
        final location = _location.text;
        final locationText = location.trim();
        final sameAllDayDays =
            savedEvent != null &&
            _allDay &&
            _initialAllDayDays == (_startDate, _endDate);
        final draft = CalendarEvent(
          id: original?.id ?? newId,
          title: savedEvent?.title == _title.text ? savedEvent!.title : title,
          start: sameAllDayDays ? savedEvent.start : start,
          end: sameAllDayDays ? savedEvent.end : end,
          category: _category,
          allDay: _allDay,
          blocksTime: original?.blocksTime ?? true,
          location: savedEvent?.location == location
              ? savedEvent!.location
              : locationText.isEmpty
              ? null
              : locationText,
          savedPlaceId: original?.savedPlaceId,
          plannedTaskId: original?.plannedTaskId,
          initialPlannedStart: original?.initialPlannedStart,
          initialPlannedEnd: original?.initialPlannedEnd,
          description: original?.description,
          color: original?.color,
        );
        if (widget.saveCalendarEdit case final save?) {
          await _saveReviewedDraft<CalendarEvent, CalendarEditConflict>(
            draft,
            save,
            review: reviewChanges,
            confirm: (conflict) => _reviewRecordChanges([
              for (final field in conflict.fields)
                (
                  field.label,
                  _calendarEditValue(conflict.saved, field),
                  _calendarEditValue(draft, field),
                ),
            ]),
          );
        } else {
          Navigator.of(context).pop(draft);
        }
      case RecordKind.note:
        final note = _noteRecord(id: newId, updated: now);
        if (widget.notePersistence case final persistence?) {
          FocusScope.of(context).unfocus();
          setState(() {
            _noteSaving = true;
            _noteSaveError = null;
          });
          NoteEditSaveResult result;
          try {
            result = await persistence.save(note, asCopy: asCopy);
          } catch (_) {
            result = NoteEditSaveResult.failed;
          }
          if (!mounted) return;
          setState(() {
            _noteSaving = false;
            _noteSaveError = result;
          });
          if (result != NoteEditSaveResult.saved) return;
        }
        if (mounted) Navigator.of(context).pop(note);
    }
  }

  void _checkpointNote() {
    final persistence = widget.notePersistence;
    if (persistence == null || _noteSaving) return;
    final original = widget.note!;
    final ticket = ++_noteCheckpointTicket;
    if (!_noteCheckpointPending) setState(() => _noteCheckpointPending = true);
    final note = _noteRecord(
      id: original.id,
      updated: original.updated,
      trimTitle: false,
    );
    unawaited(
      Future.sync(() => persistence.checkpoint(note)).then<void>(
        (saved) => _finishNoteCheckpoint(ticket, saved),
        onError: (Object _) => _finishNoteCheckpoint(ticket, false),
      ),
    );
  }

  void _finishNoteCheckpoint(int ticket, bool saved) {
    if (!mounted || ticket != _noteCheckpointTicket) return;
    setState(() {
      _noteCheckpointPending = false;
      _noteCheckpointFailed = !saved;
    });
  }

  Future<void> _saveReviewedDraft<T, C extends Object>(
    T draft,
    Future<RecordEditResult<C>> Function(T draft, C? reviewed) save, {
    required bool review,
    required Future<bool?> Function(C conflict) confirm,
  }) async {
    final previous = _recordSaveOutcome?.conflict;
    final conflict = review && previous is C ? previous : null;
    if (conflict != null) {
      _recordReviewing = true;
      final confirmed = await confirm(conflict);
      _recordReviewing = false;
      if (!mounted || confirmed != true) return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _recordSaving = true;
      _recordSaveOutcome = null;
    });
    RecordEditResult<C> outcome;
    try {
      outcome = await save(draft, conflict);
    } on Object {
      outcome = RecordEditResult<C>.failed(
        'The ${_kind.name} could not be saved. Your edits are still here.',
      );
    }
    if (!mounted) return;
    if (outcome.message == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _recordSaving = false;
      _recordSaveOutcome = outcome;
    });
  }

  Future<bool?> _reviewRecordChanges(List<(String, String, String)> changes) =>
      showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Review ${_kind.name} changes'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              for (final (label, saved, edited) in changes) ...[
                Text(label, style: Theme.of(context).textTheme.titleSmall),
                const Text('Saved value'),
                Text(saved),
                const Text('Your edit'),
                Text(edited),
                const SizedBox(height: 6),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Use my changes'),
            ),
          ],
        ),
      );

  String _taskEditValue(
    TaskItem task,
    TaskEditField field,
    TaskEditConflict conflict,
  ) {
    String timing(DateTime? date, DateTime? instant) {
      final local = instant?.toLocal();
      if (local == null) return date == null ? 'None' : _dateLabel(date);
      return '${_dateLabel(local)} · ${_timeLabel(TimeOfDay.fromDateTime(local))}';
    }

    String taskTitle(String id) =>
        conflict.relatedTitles[id] ??
        widget.taskItems.where((item) => item.id == id).firstOrNull?.title ??
        'Unavailable task';

    return switch (field) {
      TaskEditField.title => task.title,
      TaskEditField.notes =>
        task.notes?.trim().isNotEmpty == true ? task.notes! : 'None',
      TaskEditField.category => WorkspaceCategoryPalette.labelFor(
        context,
        task.category,
      ),
      TaskEditField.deadline => timing(task.date, task.dueAt),
      TaskEditField.start => timing(null, task.earliestStart),
      TaskEditField.priority => task.priority?.label ?? 'None',
      TaskEditField.duration =>
        task.estimatedMinutes == null
            ? 'None'
            : '${task.estimatedMinutes} minutes',
      TaskEditField.split =>
        task.allowSplit
            ? 'At least ${task.minimumChunkMinutes} minutes per block'
            : 'Keep in one block',
      TaskEditField.parent =>
        task.parentId == null ? 'None' : taskTitle(task.parentId!),
      TaskEditField.prerequisites =>
        task.prerequisiteIds.isEmpty
            ? 'None'
            : task.prerequisiteIds.map(taskTitle).join('\n'),
      TaskEditField.hold =>
        task.schedulingHold == null
            ? 'None'
            : [
                task.schedulingHold!.message,
                ?task.schedulingHold!.detail,
              ].join('\n'),
    };
  }

  String _calendarEditValue(CalendarEvent event, CalendarEditField field) {
    String timed(DateTime time) {
      final local = time.toLocal();
      final exact =
          local.second != 0 || local.millisecond != 0 || local.microsecond != 0
          ? ' · ${time.toUtc().toIso8601String().split('T').last}'
          : '';
      return '${_dateLabel(local)} ${_timeLabel(TimeOfDay.fromDateTime(local))} '
          '${local.timeZoneName}$exact';
    }

    return switch (field) {
      CalendarEditField.title => event.title,
      CalendarEditField.timing when event.allDay =>
        'All day\n${_dateLabel(event.start)} to '
            '${_dateLabel(_displayEndDate(event.start, event.end, allDay: true))}',
      CalendarEditField.timing =>
        'Starts ${timed(event.start)}\nEnds ${timed(event.end)}',
      CalendarEditField.category => WorkspaceCategoryPalette.labelFor(
        context,
        event.category,
      ),
      CalendarEditField.location => event.location ?? 'None',
    };
  }

  Future<void> _close() async {
    if (_saving || _noteCheckpointPending || _recordReviewing) return;
    if (_noteCheckpointFailed || _recordSaveOutcome?.message != null) {
      final recordFailed = _recordSaveOutcome?.message != null;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            recordFailed
                ? 'Discard ${_kind.name} edits?'
                : 'Close without a saved draft?',
          ),
          content: Text(
            recordFailed
                ? 'Your current edits will be lost.'
                : 'Your latest changes could not be kept on this device.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(recordFailed ? 'Discard edits' : 'Close editor'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  NoteItem _noteRecord({
    required String id,
    required DateTime updated,
    bool trimTitle = true,
  }) {
    final existing = widget.note;
    final folder = _noteFolder.text.trim();
    return NoteItem(
      id: existing?.id ?? id,
      title: widget.notePropertiesOnly
          ? existing!.title
          : trimTitle
          ? _title.text.trim()
          : _title.text,
      body: _body.text,
      updated: updated,
      category: _category.isEmpty ? null : _category,
      noteToSelf: existing?.noteToSelf ?? false,
      pinned: _notePinned,
      folder: existing != null && _noteFolder.text == (existing.folder ?? '')
          ? existing.folder
          : folder.isEmpty
          ? null
          : folder,
      tags: existing != null && _noteTagText.text == existing.tags.join(', ')
          ? existing.tags
          : noteTags(_noteTagText.text),
      links: List.unmodifiable(_noteLinks),
      archivedAt: existing?.archivedAt,
      images: existing?.images ?? const [],
    );
  }

  Future<void> _linkNoteTarget() async {
    final alreadyLinked = _noteLinks.toSet();
    final choices = [
      for (final target in widget.noteTargets)
        if (!alreadyLinked.contains(target.link)) target,
    ];
    if (choices.isEmpty) return;
    final target = await showDialog<NoteTarget>(
      context: context,
      builder: (context) => _NoteTargetPicker(targets: choices),
    );
    if (mounted && target != null) {
      setState(() => _noteLinks.add(target.link));
      _checkpointNote();
    }
  }

  String _dateLabel(DateTime date) =>
      MaterialLocalizations.of(context).formatMediumDate(date);

  String _timeLabel(TimeOfDay time) => MaterialLocalizations.of(context)
      .formatTimeOfDay(
        time,
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );

  InputDecoration _decoration(String label) {
    final radius = BorderRadius.circular(11);
    return InputDecoration(
      labelText: label,
      filled: true,
      fillColor: raisedPaper,
      floatingLabelStyle: const TextStyle(color: accent),
      labelStyle: const TextStyle(color: muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      border: OutlineInputBorder(borderRadius: radius),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: const BorderSide(color: line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: const BorderSide(color: accent, width: 1.5),
      ),
    );
  }

  Widget _kindSelector() {
    final showIcons = MediaQuery.textScalerOf(context).scale(14) <= 18;
    final labelStyle = Theme.of(context).textTheme.labelLarge
        ?.copyWith(fontWeight: FontWeight.w600);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _wash,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          children: [
            for (final kind in RecordKind.values)
              Expanded(
                child: Semantics(
                  selected: _kind == kind,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: _kind == kind ? ink : muted,
                      backgroundColor: _kind == kind ? Colors.white : null,
                      side: BorderSide(
                        color: _kind == kind ? line : Colors.transparent,
                      ),
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                      textStyle: labelStyle,
                    ),
                    onPressed: () => setState(() => _kind = kind),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (showIcons) ...[
                          Icon(
                            switch (kind) {
                              RecordKind.task => Icons.check_box_outlined,
                              RecordKind.event => Icons.calendar_today_outlined,
                              RecordKind.note => Icons.notes_rounded,
                            },
                            size: 16,
                            color: _kind == kind ? accent : muted,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Flexible(child: Text(spaceName(kind.name))),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _spaceRow() {
    final categories = WorkspaceCategoryPalette.of(context);
    return _propertyButton(
      label: 'Category',
      value: categories.pathLabelFor(_category),
      icon: Icons.folder_outlined,
      onPressed: () async {
        final id = await showWorkspaceCategoryPicker(
          context,
          categories: categories,
          selectedId: _category,
        );
        if (mounted && id != null) {
          setState(() => _category = id);
          _checkpointNote();
        }
      },
    );
  }

  Widget _propertyPanel(List<Widget> rows) {
    return Material(
      color: raisedPaper,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: line),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < rows.length; index++) ...[
            if (index > 0) const Divider(height: 1, thickness: 1, color: line),
            rows[index],
          ],
        ],
      ),
    );
  }

  Widget _propertyButton({
    required String label,
    required String value,
    required IconData icon,
    required VoidCallback onPressed,
    bool showChevron = true,
    Color valueColor = muted,
  }) {
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            child: Row(
              children: [
                Icon(icon, size: 17, color: muted),
                const SizedBox(width: 9),
                Expanded(
                  flex: 3,
                  child: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  flex: 5,
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: TextStyle(color: valueColor),
                  ),
                ),
                if (showChevron) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.expand_more_rounded, size: 17, color: muted),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _timeButton({
    required String label,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: accent,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: onPressed,
        child: Text(label),
      ),
    );
  }

  Widget _eventTimeRow({
    required bool start,
    required DateTime date,
    required TimeOfDay time,
  }) {
    final label = start ? 'Starts' : 'Ends';
    return Row(
      children: [
        Expanded(
          flex: 7,
          child: _propertyButton(
            label: label,
            value: _dateLabel(date),
            icon: Icons.calendar_today_outlined,
            showChevron: _allDay,
            valueColor: accent,
            onPressed: start ? _changeStartDate : _changeEndDate,
          ),
        ),
        if (!_allDay)
          Expanded(
            flex: 3,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 5),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: _timeButton(
                  label: _timeLabel(time),
                  tooltip: start ? 'Change start time' : 'Change end time',
                  onPressed: start ? _changeStartTime : _changeEndTime,
                ),
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> _eventFields() {
    return [
      _propertyPanel([
        ListTileTheme(
          data: const ListTileThemeData(
            minLeadingWidth: 17,
            horizontalTitleGap: 9,
          ),
          child: SwitchListTile.adaptive(
            value: _allDay,
            contentPadding: const EdgeInsets.symmetric(horizontal: 13),
            secondary: const Icon(
              Icons.schedule_outlined,
              color: muted,
              size: 17,
            ),
            title: const Text(
              'All day',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
            onChanged: (value) => setState(() {
              _allDay = value;
              _eventError = null;
            }),
          ),
        ),
        _eventTimeRow(start: true, date: _startDate, time: _startTime),
        _eventTimeRow(start: false, date: _endDate, time: _endTime),
        _spaceRow(),
      ]),
      if (_eventError case final error?) ...[
        const SizedBox(height: 8),
        Semantics(
          key: _eventErrorKey,
          liveRegion: true,
          child: Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
      const SizedBox(height: 12),
      TextFormField(
        controller: _location,
        decoration: _decoration('Location'),
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
      ),
    ];
  }

  List<Widget> _taskFields() {
    final date = _dueDate;
    return [
      _propertyPanel([
        _spaceRow(),
        Row(
          children: [
            Expanded(
              child: _propertyButton(
                label: 'Due date',
                value: date == null ? 'None' : _dateLabel(date),
                icon: Icons.event_outlined,
                onPressed: _changeDueDate,
                showChevron: date == null,
              ),
            ),
            if (date != null)
              IconButton(
                tooltip: 'Remove due date',
                onPressed: () => setState(() {
                  _dueDate = null;
                  _dueAt = null;
                  _taskError = null;
                }),
                icon: const Icon(Icons.close_rounded, size: 16, color: muted),
              ),
          ],
        ),
      ]),
      const SizedBox(height: 6),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: Semantics(
          expanded: _showTaskDetails,
          child: TextButton.icon(
            iconAlignment: IconAlignment.end,
            icon: Icon(
              _showTaskDetails
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
            ),
            onPressed: () =>
                setState(() => _showTaskDetails = !_showTaskDetails),
            label: const Text('Task details'),
          ),
        ),
      ),
      if (_showTaskDetails) ..._taskDetails(),
      if (_taskError case final error?) ...[
        const SizedBox(height: 8),
        Semantics(
          key: _taskErrorKey,
          liveRegion: true,
          child: Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    ];
  }

  List<Widget> _taskDetails() {
    final start = _earliestStart;
    final dueAt = _dueAt;
    final parentId = _taskParentId;
    final hold = _schedulingHold;
    final parent = widget.taskItems
        .where((task) => task.id == parentId)
        .firstOrNull;
    final prerequisiteLabel = switch (_prerequisiteIds.length) {
      0 => 'None',
      1 =>
        widget.taskItems
                .where((task) => task.id == _prerequisiteIds.single)
                .firstOrNull
                ?.title ??
            'Unavailable',
      _ => '${_prerequisiteIds.length} tasks',
    };
    return [
      _propertyPanel([
        _propertyButton(
          label: 'Planning hold',
          value: hold?.reason.label ?? 'None',
          icon: Icons.pause_circle_outline_rounded,
          onPressed: _changeSchedulingHold,
        ),
        if (hold != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(13, 7, 13, 12),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                [hold.message, ?hold.detail].join('\n'),
                style: const TextStyle(color: muted, fontSize: 13),
              ),
            ),
          ),
        MenuAnchor(
          builder: (context, controller, _) => _propertyButton(
            label: 'Priority',
            value: _priority?.label ?? 'None',
            icon: Icons.flag_outlined,
            onPressed: () =>
                controller.isOpen ? controller.close() : controller.open(),
          ),
          menuChildren: [
            for (final priority in <TaskPriority?>[
              null,
              ...TaskPriority.values,
            ])
              MenuItemButton(
                trailingIcon: priority == _priority
                    ? const Icon(Icons.check_rounded, size: 16, color: accent)
                    : null,
                onPressed: () => setState(() => _priority = priority),
                child: Text(priority?.label ?? 'None'),
              ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: _propertyButton(
                label: 'Earliest start',
                value: start == null
                    ? 'None'
                    : '${_dateLabel(start)} · ${_timeLabel(TimeOfDay.fromDateTime(start))}',
                icon: Icons.schedule_outlined,
                onPressed: _changeEarliestStart,
                showChevron: start == null,
              ),
            ),
            if (start != null)
              IconButton(
                tooltip: 'Remove earliest start',
                onPressed: () => setState(() {
                  _earliestStart = null;
                  _taskError = null;
                }),
                icon: const Icon(Icons.close_rounded, size: 16, color: muted),
              ),
          ],
        ),
        if (_dueDate != null)
          Row(
            children: [
              Expanded(
                child: _propertyButton(
                  label: 'Due time',
                  value: dueAt == null
                      ? 'None'
                      : _timeLabel(TimeOfDay.fromDateTime(dueAt)),
                  icon: Icons.access_time_rounded,
                  onPressed: _changeDueTime,
                  showChevron: dueAt == null,
                ),
              ),
              if (dueAt != null)
                IconButton(
                  tooltip: 'Remove due time',
                  onPressed: () => setState(() {
                    _dueAt = null;
                    _taskError = null;
                  }),
                  icon: const Icon(Icons.close_rounded, size: 16, color: muted),
                ),
            ],
          ),
        if (parentId != null || widget.taskItems.isNotEmpty)
          _propertyButton(
            label: 'Parent task',
            value: parentId == null ? 'None' : parent?.title ?? 'Unavailable',
            icon: Icons.account_tree_outlined,
            onPressed: _changeTaskParent,
          ),
        if (_prerequisiteIds.isNotEmpty ||
            widget.taskItems.any((task) => task.id != _taskId))
          _propertyButton(
            label: 'Prerequisites',
            value: prerequisiteLabel,
            icon: Icons.checklist_rounded,
            onPressed: _changePrerequisites,
          ),
        SwitchListTile.adaptive(
          title: const Text(
            'Split across blocks',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 13),
          value: _allowSplit,
          onChanged: (value) => setState(() {
            _allowSplit = value;
            _taskError = null;
          }),
        ),
      ]),
      const SizedBox(height: 12),
      TextFormField(
        key: const ValueKey('task-estimate'),
        controller: _estimate,
        decoration: _decoration('Estimated minutes'),
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.next,
        onChanged: (_) {
          if (_taskError != null) setState(() => _taskError = null);
        },
      ),
      if (_allowSplit) ...[
        const SizedBox(height: 12),
        TextFormField(
          key: const ValueKey('task-minimum-chunk'),
          controller: _minimumChunk,
          decoration: _decoration('Minimum block (minutes)'),
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.next,
          onChanged: (_) {
            if (_taskError != null) setState(() => _taskError = null);
          },
        ),
      ],
      const SizedBox(height: 12),
      TextFormField(
        key: const ValueKey('task-notes'),
        controller: _taskNotes,
        decoration: _decoration('Task notes'),
        minLines: 2,
        maxLines: 8,
        keyboardType: TextInputType.multiline,
        textCapitalization: TextCapitalization.sentences,
      ),
    ];
  }

  List<Widget> _noteFields() => [
    if (_previewNote)
      DecoratedBox(
        decoration: BoxDecoration(
          color: raisedPaper,
          border: Border.all(color: line),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: _body.text.trim().isEmpty
              ? const Text(
                  'This note is empty.',
                  style: TextStyle(color: muted),
                )
              : NotePreview(
                  note: _noteRecord(id: 'preview', updated: widget.date),
                  targets: widget.noteTargets,
                ),
        ),
      )
    else
      TextFormField(
        key: const ValueKey('note-markdown-source'),
        controller: _body,
        autofillHints: null,
        onChanged: (_) => _checkpointNote(),
        decoration: _decoration('Note'),
        minLines: 4,
        maxLines: 12,
        keyboardType: TextInputType.multiline,
        textCapitalization: TextCapitalization.sentences,
      ),
    const SizedBox(height: 5),
    Wrap(
      spacing: 4,
      children: [
        TextButton.icon(
          icon: Icon(
            _previewNote ? Icons.edit_outlined : Icons.visibility_outlined,
            size: 16,
          ),
          label: Text(_previewNote ? 'Edit text' : 'Preview'),
          onPressed: () {
            FocusScope.of(context).unfocus();
            setState(() => _previewNote = !_previewNote);
          },
        ),
        Semantics(
          expanded: _showNoteDetails,
          child: TextButton.icon(
            icon: Icon(
              _showNoteDetails
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
              size: 18,
            ),
            iconAlignment: IconAlignment.end,
            label: const Text('Organise'),
            onPressed: () =>
                setState(() => _showNoteDetails = !_showNoteDetails),
          ),
        ),
      ],
    ),
    if (_showNoteDetails) ..._noteProperties(),
  ];

  List<Widget> _noteProperties() => [
    _propertyPanel([
      _spaceRow(),
      SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 13),
        title: const Text('Pin note'),
        value: _notePinned,
        onChanged: (pinned) {
          setState(() => _notePinned = pinned);
          _checkpointNote();
        },
      ),
    ]),
    const SizedBox(height: 10),
    TextFormField(
      key: const ValueKey('note-folder'),
      controller: _noteFolder,
      onChanged: (_) => _checkpointNote(),
      decoration: _decoration('Folder'),
      textInputAction: TextInputAction.next,
      textCapitalization: TextCapitalization.words,
    ),
    const SizedBox(height: 10),
    TextFormField(
      key: const ValueKey('note-tags'),
      controller: _noteTagText,
      onChanged: (_) => _checkpointNote(),
      decoration: _decoration('Tags')
          .copyWith(hintText: 'Separate tags with commas'),
    ),
    if (_noteLinks.isNotEmpty || widget.noteTargets.isNotEmpty) ...[
      const SizedBox(height: 10),
      _propertyPanel([
        for (final link in _noteLinks)
          ListTile(
            title: Text(
              widget.noteTargets
                      .where((target) => target.link == link)
                      .firstOrNull
                      ?.title ??
                  link.title ??
                  link.kind.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(link.kind.label),
            trailing: IconButton(
              tooltip: 'Remove ${link.kind.label.toLowerCase()} link',
              onPressed: () {
                setState(() => _noteLinks.remove(link));
                _checkpointNote();
              },
              icon: const Icon(Icons.close_rounded, size: 19),
            ),
          ),
        if (widget.noteTargets.any(
          (target) => !_noteLinks.contains(target.link),
        ))
          ListTile(
            leading: const Icon(Icons.link_rounded, color: accent),
            title: const Text('Link task or event'),
            trailing: const Icon(Icons.chevron_right_rounded, color: muted),
            onTap: _linkNoteTarget,
          ),
      ]),
    ],
  ];

  Widget _editorFields(double inset) {
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 2, inset, 14),
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_editing && widget.initialEventRange == null) ...[
              _kindSelector(),
              const SizedBox(height: 18),
            ],
            if (widget.notePropertiesOnly)
              ..._noteProperties()
            else ...[
              TextFormField(
                controller: _title,
                autofillHints: _kind == RecordKind.note ? null : const [],
                onChanged: (_) => _checkpointNote(),
                focusNode: _titleFocus,
                autofocus: !_editing,
                decoration: _decoration('Title'),
                style: const TextStyle(
                  color: ink,
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -.3,
                ),
                textCapitalization: TextCapitalization.sentences,
                textInputAction: widget.initialEventRange == null
                    ? TextInputAction.next
                    : TextInputAction.done,
                onFieldSubmitted: widget.initialEventRange == null
                    ? null
                    : (_) => _save(),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter a title.'
                    : null,
              ),
              const SizedBox(height: 14),
              ...switch (_kind) {
                RecordKind.task => _taskFields(),
                RecordKind.event => _eventFields(),
                RecordKind.note => _noteFields(),
              },
            ],
          ],
        ),
      ),
    );
  }

  Widget _header(double inset) {
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(inset, 10, inset - 3, 10),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                widget.notePropertiesOnly
                    ? 'Note details'
                    : _editing
                    ? 'Edit ${_kind.name}'
                    : widget.initialEventRange != null
                    ? 'New event'
                    : 'Add item',
                style: const TextStyle(
                  color: ink,
                  fontSize: 24,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -.65,
                  height: 1.13,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: _saving || _noteCheckpointPending ? null : _close,
            style: IconButton.styleFrom(
              backgroundColor: _wash,
              foregroundColor: muted,
              minimumSize: const Size.square(44),
            ),
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _footer(double inset, bool mobile) {
    final conflict = _noteSaveError == NoteEditSaveResult.conflict;
    final message =
        _recordSaveOutcome?.message ??
        switch (_noteSaveError) {
          NoteEditSaveResult.conflict =>
            'The saved note changed. Save your edits as a copy.',
          NoteEditSaveResult.failed =>
            'Changes could not be saved. Your edits are still here.',
          _ when _noteCheckpointFailed =>
            'Draft storage is unavailable. Save before closing.',
          _ => null,
        };
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: line)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(inset, 11, inset, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            if (message != null)
              Semantics(
                container: true,
                excludeSemantics: true,
                liveRegion: true,
                label: message,
                child: Text(
                  message,
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
              ),
            if (_recordSaveOutcome?.conflict != null)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: () => _save(reviewChanges: true),
                  child: const Text('Review changes'),
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: SizedBox(
                width: mobile ? double.infinity : null,
                child: FilledButton(
                  onPressed: _saving ? null : () => _save(asCopy: conflict),
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(112, 46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(switch (_noteSaveError) {
                    _ when _saving => 'Saving…',
                    _ when _recordSaveOutcome?.message != null => 'Retry save',
                    NoteEditSaveResult.conflict => 'Save as copy',
                    NoteEditSaveResult.failed => 'Retry save',
                    _ => _editing ? 'Save changes' : 'Add ${_kind.name}',
                  }),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mobile = MediaQuery.sizeOf(context).width < 720;
    final padding = MediaQuery.viewInsetsOf(context);
    final inset = mobile ? 20.0 : 25.0;
    final content = AnimatedPadding(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      padding: EdgeInsets.only(bottom: mobile ? padding.bottom : 0),
      child: Material(
        color: paper,
        child: SafeArea(
          top: false,
          left: false,
          right: false,
          bottom: mobile,
          child: Align(
            alignment: Alignment.topCenter,
            widthFactor: 1,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final header = _header(inset);
                  final fields = ExcludeFocus(
                    excluding: _recordSaving,
                    child: AbsorbPointer(
                      absorbing: _saving,
                      child: _editorFields(inset),
                    ),
                  );
                  final footer = _footer(inset, mobile);
                  final minHeight = MediaQuery.textScalerOf(context).scale(245);
                  if (constraints.maxHeight < minHeight) {
                    return SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [header, fields, footer],
                      ),
                    );
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      header,
                      Flexible(child: SingleChildScrollView(child: fields)),
                      footer,
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    if (widget.notePersistence == null && widget.saveTaskEdit == null) {
      return content;
    }
    return PopScope<Object>(
      canPop:
          !_saving &&
          !_noteCheckpointPending &&
          !_noteCheckpointFailed &&
          _recordSaveOutcome?.message == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_recordSaving && _recordSaveOutcome?.message != null) {
          unawaited(_close());
        }
      },
      child: content,
    );
  }
}

class _NoteTargetPicker extends StatefulWidget {
  const _NoteTargetPicker({required this.targets});

  final List<NoteTarget> targets;

  @override
  State<_NoteTargetPicker> createState() => _NoteTargetPickerState();
}

class _NoteTargetPickerState extends State<_NoteTargetPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final targets = _query.isEmpty
        ? widget.targets
        : widget.targets
              .where((target) => target.title.toLowerCase().contains(_query))
              .toList();
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: SizedBox(
        width: 420,
        height: 380,
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (constraints.maxHeight >= 190)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 9, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Link a record',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close link picker',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
              if (constraints.maxHeight >= 130)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
                  child: TextField(
                    onChanged: (value) =>
                        setState(() => _query = value.trim().toLowerCase()),
                    decoration: const InputDecoration(
                      labelText: 'Find a task or event',
                      prefixIcon: Icon(Icons.search_rounded),
                      isDense: true,
                    ),
                  ),
                ),
              Expanded(
                child: targets.isEmpty
                    ? const Center(child: Text('No matching records.'))
                    : ListView.builder(
                        itemCount: targets.length,
                        itemBuilder: (context, index) {
                          final target = targets[index];
                          return ListTile(
                            leading: Icon(switch (target.kind) {
                              NoteLinkKind.task => Icons.check_box_outlined,
                              NoteLinkKind.event =>
                                Icons.calendar_today_outlined,
                            }),
                            title: Text(
                              target.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(target.kind.label),
                            onTap: () => Navigator.pop(context, target),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TaskSchedulingHoldDialog extends StatefulWidget {
  const _TaskSchedulingHoldDialog({required this.initial});

  final TaskSchedulingHold? initial;

  @override
  State<_TaskSchedulingHoldDialog> createState() =>
      _TaskSchedulingHoldDialogState();
}

class _TaskSchedulingHoldDialogState extends State<_TaskSchedulingHoldDialog> {
  final _form = GlobalKey<FormState>();
  late final _detail = TextEditingController(text: widget.initial?.detail);
  late var _reason =
      widget.initial?.reason ?? TaskSchedulingHoldReason.appointmentTime;

  @override
  void dispose() {
    _detail.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final detail = _detail.text.trim();
    Navigator.of(context).pop((
      hold: TaskSchedulingHold(
        reason: _reason,
        detail: detail.isEmpty ? null : detail,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Planning hold'),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          DropdownButtonFormField<TaskSchedulingHoldReason>(
            isExpanded: true,
            initialValue: _reason,
            decoration: const InputDecoration(labelText: 'Still needed'),
            items: [
              for (final reason in TaskSchedulingHoldReason.values)
                DropdownMenuItem(
                  value: reason,
                  child: Text(reason.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _reason = value);
            },
          ),
          TextFormField(
            controller: _detail,
            minLines: 1,
            maxLines: 3,
            maxLength: maxTaskSchedulingHoldDetailLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Details (optional)',
              counterText: '',
            ),
            validator: (value) =>
                (value?.trim().length ?? 0) > maxTaskSchedulingHoldDetailLength
                ? 'Use fewer characters.'
                : null,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      if (widget.initial != null)
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop((hold: null as TaskSchedulingHold?)),
          child: const Text('Resolve hold'),
        ),
      FilledButton(onPressed: _save, child: const Text('Save hold')),
    ],
  );
}

class _TaskPicker extends StatefulWidget {
  const _TaskPicker({
    required this.tasks,
    required this.initiallySelected,
    required this.multiple,
  });

  final List<TaskItem> tasks;
  final List<String> initiallySelected;
  final bool multiple;

  @override
  State<_TaskPicker> createState() => _TaskPickerState();
}

class _TaskPickerState extends State<_TaskPicker> {
  late final _selected = widget.initiallySelected.toSet();
  String _query = '';

  void _choose(List<String> ids) => Navigator.pop(context, ids);

  void _toggle(String id, bool? checked) => setState(() {
    if (checked == true) {
      _selected.add(id);
    } else {
      _selected.remove(id);
    }
  });

  @override
  Widget build(BuildContext context) {
    final filtered = widget.tasks
        .where((task) => task.title.toLowerCase().contains(_query))
        .toList();
    final unavailable = widget.multiple
        ? _selected.difference({
            for (final task in widget.tasks) task.id,
          }).toList()
        : const <String>[];
    final extraRows = widget.multiple ? unavailable.length : 1;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.multiple
                          ? 'Choose prerequisites'
                          : 'Choose parent task',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: widget.multiple
                        ? 'Close prerequisite picker'
                        : 'Close parent picker',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: 1 + extraRows + filtered.length,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                      child: TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search_rounded),
                          hintText: 'Find a task',
                        ),
                        onChanged: (text) =>
                            setState(() => _query = text.trim().toLowerCase()),
                      ),
                    );
                  }
                  if (!widget.multiple && index == 1) {
                    return ListTile(
                      title: const Text('No parent'),
                      selected: _selected.isEmpty,
                      onTap: () => _choose(const []),
                    );
                  }
                  if (widget.multiple && index <= unavailable.length) {
                    final id = unavailable[index - 1];
                    return CheckboxListTile(
                      title: const Text('Unavailable prerequisite'),
                      value: true,
                      onChanged: (checked) => _toggle(id, checked),
                    );
                  }
                  final task = filtered[index - 1 - extraRows];
                  if (widget.multiple) {
                    return CheckboxListTile(
                      key: ValueKey(task.id),
                      title: Text(task.title),
                      subtitle: Text(
                        task.done ? 'Completed' : spaceName(task.category),
                      ),
                      value: _selected.contains(task.id),
                      onChanged: (checked) => _toggle(task.id, checked),
                    );
                  }
                  return ListTile(
                    title: Text(task.title),
                    subtitle: Text(spaceName(task.category)),
                    selected: _selected.contains(task.id),
                    onTap: () => _choose([task.id]),
                  );
                },
              ),
            ),
            if (widget.multiple)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: () => _choose(_selected.toList()),
                    child: const Text('Apply prerequisites'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
