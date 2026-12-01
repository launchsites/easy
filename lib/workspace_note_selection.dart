part of 'main.dart';

final _noteBacklinks = Expando<Map<NoteLink, List<NoteItem>>>();
final _selectionWhitespace = RegExp(r'\s+');

extension _WorkspaceNoteSelection on _WorkspaceState {
  List<NoteItem> _notesLinkingTo(Object record) {
    final link = switch (record) {
      TaskItem task => NoteLink(kind: NoteLinkKind.task, id: task.id),
      CalendarEvent event => NoteLink(
        kind: NoteLinkKind.event,
        id: event.recurringSeriesId ?? event.id,
      ),
      _ => null,
    };
    if (link == null) return const [];
    final notes = _data.notes;
    var index = _noteBacklinks[notes];
    if (index == null) {
      index = <NoteLink, List<NoteItem>>{};
      for (final note in notes) {
        for (final reference in note.links.toSet()) {
          index.putIfAbsent(reference, () => []).add(note);
        }
      }
      _noteBacklinks[notes] = index;
    }
    return index[link] ?? const [];
  }

  Future<void> _openLinkedSourceNote(NoteItem source) async {
    final note = _activeNote(source.id);
    if (note == null) {
      _inform('The linked note is unavailable.');
      return;
    }
    await _openRecord(note);
  }

  Future<void> _openNoteSelectionDraft(
    NoteItem source,
    NoteSelectionDraft selection,
  ) async {
    final text = selection.text.replaceAll(_selectionWhitespace, ' ').trim();
    if (text.isEmpty || _reviewSaving) return;
    final edits = _desktopNoteEdits;
    if (edits != null && !await edits.flush(source.id)) {
      if (mounted) _inform('Save the note before creating a linked draft.');
      return;
    }
    if (!mounted) return;
    final current = _activeNote(source.id);
    if (current == null) {
      _inform('The source note is unavailable.');
      return;
    }
    final categories = _categories();
    final sourceCategory = _catalog.canonicalId(current.category);
    final category =
        sourceCategory == '' || categories.containsKey(sourceCategory)
        ? sourceCategory
        : _preferredFocusCategory;
    await _showEditor(
      QuickCapture(
        date: _today,
        kind: selection.kind == NoteLinkKind.task
            ? RecordKind.task
            : RecordKind.event,
        initialText: text,
        lockKind: true,
        initialCategory: category,
        initialTaskCategory: category,
        initialTaskDate: _captureDefaults.dateFor(_today),
        categories: categories,
        onSave: (record) => _saveLinkedNoteCapture(source.id, record),
      ),
      allowImplicitDismissal: false,
    );
  }

  Future<String?> _saveLinkedNoteCapture(String noteId, Object record) async {
    const retry =
        'The linked draft could not be saved. Your text is still here.';
    try {
      if (!await _refreshSavedWorkspace()) return retry;
      final source = _activeNote(noteId);
      if (source == null) {
        return 'The source note is unavailable. Restore it before saving this draft.';
      }
      final previous = _data;
      final NoteLink link;
      final WorkspaceData withRecord;
      List<InternalRecurringEvent>? addedSeries;
      switch (record) {
        case TaskItem task:
          link = NoteLink(
            kind: NoteLinkKind.task,
            id: task.id,
            title: task.title,
          );
          final existing = previous.tasks
              .where((item) => item.id == task.id)
              .firstOrNull;
          if (existing != null) {
            return source.links.contains(link) &&
                    jsonEncode(workspaceTaskJson(existing)) ==
                        jsonEncode(workspaceTaskJson(task))
                ? null
                : retry;
          }
          withRecord = previous.copyWith(tasks: [...previous.tasks, task]);
        case TypedCalendarSeries(:final original, :final series):
          link = NoteLink(
            kind: NoteLinkKind.event,
            id: series.id,
            title: original.title,
          );
          final masters = readInternalSeries(
            previous.sections[_recurringEventsKey],
          );
          final existingMaster = masters
              .where((value) => value.id == series.id)
              .firstOrNull;
          final existingOriginal = previous.events
              .where((event) => event.id == series.id)
              .firstOrNull;
          if (existingMaster != null || existingOriginal != null) {
            return source.links.contains(link) &&
                    existingMaster != null &&
                    existingOriginal != null &&
                    jsonEncode(existingMaster.toJson()) ==
                        jsonEncode(series.toJson()) &&
                    jsonEncode(workspaceEventJson(existingOriginal)) ==
                        jsonEncode(workspaceEventJson(original))
                ? null
                : retry;
          }
          if (masters.length >= 500) return 'Too many repeating events.';
          addedSeries = [...masters, series];
          withRecord = previous
              .copyWith(events: [...previous.events, original])
              .withSection(_recurringEventsKey, [
                for (final master in addedSeries) master.toJson(),
              ]);
        case CalendarEvent event when !event.isReadOnly:
          link = NoteLink(
            kind: NoteLinkKind.event,
            id: event.id,
            title: event.title,
          );
          final existing = previous.events
              .where((item) => item.id == event.id)
              .firstOrNull;
          if (existing != null) {
            return source.links.contains(link) &&
                    jsonEncode(workspaceEventJson(existing)) ==
                        jsonEncode(workspaceEventJson(event))
                ? null
                : retry;
          }
          withRecord = previous.copyWith(events: [...previous.events, event]);
        default:
          return retry;
      }
      final linked = source.withLink(link, updated: DateTime.now());
      await _commitReviewedData(
        previous,
        withRecord.copyWith(
          notes: _upsert(previous.notes, linked, (note) => note.id),
        ),
      );
      if (addedSeries case final series? when mounted) {
        _setWorkspaceState(() => _assignEventSeries(series));
        _refreshCalendarViews();
      }
      return null;
    } on Object {
      return retry;
    }
  }
}
