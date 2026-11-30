import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'calendar_page.dart';
import 'capture/capture_archive.dart';
import 'list_pages.dart';
import 'notes/note_trash.dart';
import 'ui_theme.dart';

export 'ui_theme.dart';

const spaceColors = <String, Color>{
  'work': Color(0xff4e6c9b),
  'personal': Color(0xff8a6235),
  'study': Color(0xff775d96),
  'gym': Color(0xff975b4b),
  'health': Color(0xff44734f),
};

Color spaceColor(String category) =>
    spaceColors[category.toLowerCase()] ?? accent;

String spaceName(String category) => category.isEmpty
    ? 'General'
    : '${category[0].toUpperCase()}${category.substring(1)}';

DateTime dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);

DateTime plusDays(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);

bool sameDay(DateTime first, DateTime second) =>
    first.year == second.year &&
    first.month == second.month &&
    first.day == second.day;

class WorkspaceData {
  WorkspaceData({
    required this.events,
    required this.tasks,
    required this.notes,
    this.captures = const [],
    Map<String, Object?> sections = const {},
  }) : sections = Map.unmodifiable(sections);

  final List<CalendarEvent> events;
  final List<TaskItem> tasks;
  final List<NoteItem> notes;
  final List<CaptureArchiveEntry> captures;
  final Map<String, Object?> sections;
  late final List<NoteTrashEntry> noteTrash = readNoteTrash(
    sections[deletedNotesSection],
  );

  WorkspaceData copyWith({
    List<CalendarEvent>? events,
    List<TaskItem>? tasks,
    List<NoteItem>? notes,
    List<CaptureArchiveEntry>? captures,
    Map<String, Object?>? sections,
  }) => WorkspaceData(
    events: events ?? this.events,
    tasks: tasks ?? this.tasks,
    notes: notes ?? this.notes,
    captures: captures ?? this.captures,
    sections: sections ?? this.sections,
  );

  WorkspaceData withSection(String key, Object? value) =>
      copyWith(sections: {...sections, key: value});

  WorkspaceData withNoteTrash({
    required Iterable<NoteItem> active,
    required Iterable<NoteTrashEntry> deleted,
  }) {
    final entries = List.unmodifiable(deleted.map((entry) => entry.toJson()));
    final updated = {...sections};
    if (entries.isEmpty) {
      updated.remove(deletedNotesSection);
    } else {
      updated[deletedNotesSection] = entries;
    }
    return copyWith(notes: List.unmodifiable(active), sections: updated);
  }

  factory WorkspaceData.samples(DateTime today) {
    DateTime at(int hour, [int minute = 0, int days = 0]) =>
        DateTime(today.year, today.month, today.day + days, hour, minute);

    return WorkspaceData(
      events: [
        CalendarEvent(
          id: 'sample-review',
          title: 'Studio review',
          start: at(9, 30),
          end: at(10, 15),
          category: 'work',
          location: 'Studio',
        ),
        CalendarEvent(
          id: 'sample-reading',
          title: 'Reading block',
          start: at(13),
          end: at(14),
          category: 'study',
          location: 'Library',
        ),
        CalendarEvent(
          id: 'sample-training',
          title: 'Strength training',
          start: at(17, 30),
          end: at(18, 15),
          category: 'gym',
          location: 'Gym',
        ),
        CalendarEvent(
          id: 'sample-coffee',
          title: 'Coffee with Alex',
          start: at(11, 0, 1),
          end: at(11, 45, 1),
          category: 'personal',
        ),
        CalendarEvent(
          id: 'sample-planning',
          title: 'Project planning',
          start: at(10, 0, 2),
          end: at(11, 0, 2),
          category: 'work',
        ),
        CalendarEvent(
          id: 'sample-class',
          title: 'Evening class',
          start: at(16, 30, 3),
          end: at(18, 0, 3),
          category: 'study',
        ),
      ],
      tasks: [
        TaskItem(
          id: 'sample-venue',
          title: 'Send venue options',
          category: 'work',
          date: plusDays(today, -1),
          done: false,
        ),
        TaskItem(
          id: 'sample-outline',
          title: 'Send the project outline',
          category: 'work',
          date: today,
          done: false,
          estimatedMinutes: 45,
          priority: TaskPriority.high,
        ),
        TaskItem(
          id: 'sample-chapters',
          title: 'Review chapter notes',
          category: 'study',
          date: today,
          done: false,
          estimatedMinutes: 35,
        ),
        TaskItem(
          id: 'sample-set-log',
          title: 'Log today’s working sets',
          category: 'gym',
          date: today,
          done: false,
        ),
        TaskItem(
          id: 'sample-session-note',
          title: 'Review the last session',
          category: 'gym',
          date: null,
          done: false,
        ),
        TaskItem(
          id: 'sample-pickup',
          title: 'Pick up a prescription',
          category: 'health',
          date: plusDays(today, 1),
          done: false,
        ),
        TaskItem(
          id: 'sample-travel',
          title: 'Check weekend train times',
          category: 'personal',
          date: null,
          done: false,
        ),
        TaskItem(
          id: 'sample-notebook',
          title: 'Order a replacement notebook',
          category: 'personal',
          date: plusDays(today, -1),
          done: true,
        ),
      ],
      notes: [
        NoteItem(
          id: 'sample-daily-note',
          title: 'Get the outline out first',
          body: 'Keep the first work block clear until the draft is sent.',
          updated: today,
          noteToSelf: true,
        ),
        NoteItem(
          id: 'sample-studio-note',
          title: 'Studio review notes',
          body: 'Walk through the first draft together.\n\nDecisions to make\n• Confirm the scope for Friday.\n• Choose what to take into the second draft.',
          updated: today,
        ),
        NoteItem(
          id: 'sample-reading-note',
          title: 'Reading list',
          body: 'Start here on the next library visit.\n\n• The Creative Act\n• A Field Guide to Getting Lost\n• The Practice of Everyday Life',
          updated: plusDays(today, -2),
        ),
        NoteItem(
          id: 'sample-weekend-note',
          title: 'A weekend in Glasgow',
          body: 'Take the train before lunch. Meet at the bookshop and come back Sunday evening.',
          updated: plusDays(today, -4),
        ),
        NoteItem(
          id: 'sample-training-note',
          title: 'Keep the warm-up repeatable',
          body: 'Bring the session log and record how the last set felt.',
          updated: plusDays(today, -6),
          category: 'gym',
          noteToSelf: true,
        ),
      ],
    );
  }

  factory WorkspaceData.decode(String raw) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    return WorkspaceData(
      sections: {
        for (final entry in data.entries)
          if (!const {
            'events',
            'tasks',
            'notes',
            'captures',
          }.contains(entry.key))
            entry.key: entry.value,
      },
      events: [
        for (final event in data['events'] as List<dynamic>)
          CalendarEvent(
            id: event['id'] as String,
            title: event['title'] as String,
            start: _readEventTime(
              event['start'] as String,
              event['allDay'] as bool,
            ),
            end: _readEventTime(
              event['end'] as String,
              event['allDay'] as bool,
            ),
            category: event['category'] as String,
            allDay: event['allDay'] as bool,
            location: event['location'] as String?,
            savedPlaceId: event['savedPlaceId'] as String?,
            plannedTaskId: event['plannedTaskId'] as String?,
            initialPlannedStart: DateTime.tryParse(
              event['initialPlannedStart'] as String? ?? '',
            ),
            initialPlannedEnd: DateTime.tryParse(
              event['initialPlannedEnd'] as String? ?? '',
            ),
            description: event['description'] as String?,
          ),
      ],
      tasks: [
        for (final task in data['tasks'] as List<dynamic>)
          TaskItem(
            id: task['id'] as String,
            title: task['title'] as String,
            category: task['category'] as String,
            date: task['date'] == null
                ? null
                : DateTime.parse(task['date'] as String),
            done: task['done'] as bool,
            estimatedMinutes: task['estimatedMinutes'] as int?,
            priority: TaskPriority.values
                .where((value) => value.name == task['priority'])
                .firstOrNull,
            parentId: task['parentId'] as String?,
            notes: task['notes'] as String?,
            earliestStart: DateTime.tryParse(
              task['earliestStart'] as String? ?? '',
            ),
            dueAt: DateTime.tryParse(task['dueAt'] as String? ?? ''),
            completedAt: DateTime.tryParse(
              task['completedAt'] as String? ?? '',
            ),
            schedulingHold: TaskSchedulingHold.decode(task['schedulingHold']),
            prerequisiteIds: List.unmodifiable(
              (task['prerequisiteIds'] as List?)?.cast<String>() ??
                  const <String>[],
            ),
            allowSplit: task['allowSplit'] as bool? ?? false,
            minimumChunkMinutes: task['minimumChunkMinutes'] as int? ?? 15,
          ),
      ],
      notes: [
        for (final note in data['notes'] as List<dynamic>)
          NoteItem.fromJson(note as Map<String, dynamic>),
      ],
      captures: [
        for (final capture in (data['captures'] as List<dynamic>? ?? const []))
          CaptureArchiveEntry.fromJson(capture as Map<String, dynamic>),
      ],
    );
  }

  String encode() => jsonEncode({
    ...sections,
    if (captures.isNotEmpty)
      'captures': captures.map((entry) => entry.toJson()).toList(),
    'events': [
      for (final event in events)
        {
          'id': event.id,
          'title': event.title,
          'start': _writeEventTime(event.start, event.allDay),
          'end': _writeEventTime(event.end, event.allDay),
          'category': event.category,
          'allDay': event.allDay,
          'location': event.location,
          if (event.savedPlaceId != null) 'savedPlaceId': event.savedPlaceId,
          if (event.description != null) 'description': event.description,
          if (event.plannedTaskId != null) 'plannedTaskId': event.plannedTaskId,
          if (event.initialPlannedStart != null)
            'initialPlannedStart': event.initialPlannedStart!
                .toUtc()
                .toIso8601String(),
          if (event.initialPlannedEnd != null)
            'initialPlannedEnd': event.initialPlannedEnd!
                .toUtc()
                .toIso8601String(),
        },
    ],
    'tasks': [
      for (final task in tasks)
        {
          'id': task.id,
          'title': task.title,
          'category': task.category,
          'date': task.date?.toIso8601String(),
          'done': task.done,
          if (task.estimatedMinutes != null)
            'estimatedMinutes': task.estimatedMinutes,
          if (task.priority != null) 'priority': task.priority!.name,
          if (task.parentId != null) 'parentId': task.parentId,
          if (task.notes != null) 'notes': task.notes,
          if (task.earliestStart != null)
            'earliestStart': task.earliestStart!.toIso8601String(),
          if (task.dueAt != null)
            'dueAt': task.dueAt!.toUtc().toIso8601String(),
          if (task.completedAt != null)
            'completedAt': task.completedAt!.toUtc().toIso8601String(),
          if (task.schedulingHold case final hold?)
            'schedulingHold': hold.toJson(),
          if (task.prerequisiteIds.isNotEmpty)
            'prerequisiteIds': task.prerequisiteIds,
          if (task.allowSplit) 'allowSplit': true,
          if (task.minimumChunkMinutes != 15)
            'minimumChunkMinutes': task.minimumChunkMinutes,
        },
    ],
    'notes': [for (final note in notes) note.toJson()],
  });
}

DateTime _readEventTime(String value, bool allDay) {
  final time = DateTime.parse(value);
  return allDay ? time : time.toLocal();
}

String _writeEventTime(DateTime value, bool allDay) =>
    (allDay ? value : value.toUtc()).toIso8601String();
