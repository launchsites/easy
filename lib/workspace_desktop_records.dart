part of 'main.dart';

enum _NoteMenuAction { details, photos, duplicate, export, archive, delete }

extension _WorkspaceDesktopRecords on _WorkspaceState {
  Future<bool> _mayCloseWorkoutPlans() async {
    if (_confirmingWorkoutExit) return false;
    final panel = _workoutPanelKey.currentState;
    if (panel == null) return true;
    _confirmingWorkoutExit = true;
    try {
      return await panel.confirmLeaving();
    } finally {
      _confirmingWorkoutExit = false;
    }
  }

  Future<void> _createTimedEvent(DateTimeRange range) async {
    if (_reviewSaving) return;
    final calendar = _calendarPreferences?.defaultWriteCalendar;
    final result = await _showEditor(
      RecordEditor(
        date: range.start,
        kind: RecordKind.event,
        initialEventRange: range,
        initialCategory: calendar?.accountId == _localCalendarAccount
            ? (calendar!.calendarId == 'general' ? '' : calendar.calendarId)
            : _preferredFocusCategory,
      ),
    );
    if (!mounted || result is! CalendarEvent) return;
    _saveRecord(result);
    _changeDate(result.start);
  }

  Future<NoteItem> _saveDesktopNote(
    NoteItem expected,
    String title,
    String body,
  ) async {
    while (_reviewSaving && mounted) {
      await _pendingSave;
    }
    if (!mounted) throw StateError('The workspace closed.');
    final previous = _data;
    final current = previous.notes
        .where((note) => note.id == expected.id)
        .firstOrNull;
    if (current == null && !_newDesktopNoteIds.contains(expected.id) ||
        current != null &&
            (current.title != expected.title ||
                current.body != expected.body)) {
      throw const NoteEditConflict();
    }
    final trimmedTitle = title.trim();
    if (current == null && trimmedTitle.isEmpty && body.trim().isEmpty) {
      return expected;
    }
    final updated = (current ?? expected).withContent(
      title: trimmedTitle.isEmpty ? 'Untitled' : trimmedTitle,
      body: body,
      updated: DateTime.now(),
    );
    try {
      await _commitReviewedData(
        previous,
        previous.copyWith(
          notes: _upsert(previous.notes, updated, (note) => note.id),
        ),
      );
    } on WorkspaceRevisionConflict {
      throw const NoteEditConflict();
    }
    _newDesktopNoteIds.remove(updated.id);
    return updated;
  }

  Future<void> _runNoteAction(NoteItem note, _NoteMenuAction action) async {
    if (action == _NoteMenuAction.photos) {
      await _openNotePhotos(note);
      return;
    }
    if (action == _NoteMenuAction.export) {
      await _exportNoteMarkdown(note);
      return;
    }
    if (action == _NoteMenuAction.duplicate) {
      await _confirmDuplicateNote(note);
      return;
    }
    if (action == _NoteMenuAction.archive) {
      await _requestNoteArchive(note);
      return;
    }
    final edits = _desktopNoteEdits;
    if (edits != null && !await edits.flush(note.id)) return;
    if (!mounted) return;
    final current = _data.notes.where((item) => item.id == note.id).firstOrNull;
    if (current == null) return;
    if (action == _NoteMenuAction.delete) {
      await _deleteRecord(current);
    } else {
      await _editWorkspaceNote(current, propertiesOnly: true);
    }
  }

  Widget _desktopNote(NoteItem note) {
    final isNew = _newDesktopNoteIds.contains(note.id);
    final edits = _desktopNoteEdits ??= DesktopNoteEdits(
      save: _saveDesktopNote,
      recovery: _noteDraftStore,
    );
    return Column(
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 16, top: 10),
            child: IconButton(
              tooltip: 'Close details',
              onPressed: _closeDesktopRecord,
              icon: const BackButtonIcon(),
            ),
          ),
        ),
        Expanded(
          child: DesktopNoteEditor(
            note: note,
            edits: edits,
            autofocus: isNew,
            isNew: isNew,
            onRecovery: _openNoteRecovery,
            targets: _noteTargets(),
            onOpenLink: _openNoteLink,
            onCreateFromSelection: (selection) =>
                _openNoteSelectionDraft(note, selection),
            actions: isNew
                ? null
                : PopupMenuButton<_NoteMenuAction>(
                    tooltip: 'Note options',
                    onSelected: (item) => _runNoteAction(note, item),
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: _NoteMenuAction.details,
                        child: Text('Note details'),
                      ),
                      PopupMenuItem(
                        value: _NoteMenuAction.photos,
                        child: Text(
                          note.images.isEmpty
                              ? 'Photos'
                              : 'Photos (${note.images.length})',
                        ),
                      ),
                      const PopupMenuItem(
                        value: _NoteMenuAction.duplicate,
                        child: Text('Duplicate note'),
                      ),
                      const PopupMenuItem(
                        value: _NoteMenuAction.export,
                        child: Text('Export Markdown'),
                      ),
                      PopupMenuItem(
                        value: _NoteMenuAction.archive,
                        child: Text(
                          note.archived ? 'Unarchive note' : 'Archive note',
                        ),
                      ),
                      const PopupMenuItem(
                        value: _NoteMenuAction.delete,
                        child: Text('Move to Recently Deleted'),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _desktopRecordDetails(Object record, {bool centered = false}) {
    final appleAction = _appleActionFor(record);
    final task = record is TaskItem ? record : null;
    final event = record is CalendarEvent ? record : null;
    return _RecordDetails(
      record: record,
      centered: centered,
      onClose: _closeDesktopRecord,
      onEdit: () => _editRecord(record),
      onDelete: () => _deleteRecord(record),
      linkedNotes: _notesLinkingTo(record),
      onOpenLinkedNote: _openLinkedSourceNote,
      onToggleDone: task == null ? null : () => _toggleTask(task),
      onEstimate: task != null && _canEstimate(task)
          ? () => _suggestDuration(task)
          : null,
      appleActionLabel: appleAction?.label,
      onAppleCopy: appleAction != null && event != null
          ? () => _appleRecordAction(event, appleAction)
          : null,
      repeatingTask: _repeatingTask(record) != null,
      onRepeat: switch (record) {
        CalendarEvent event when _canRepeatEvent(event) =>
          () => _setEventRepeat(event),
        TaskItem task when _canRepeatTask(task) => () => _setTaskRepeat(task),
        _ => null,
      },
      onAssignPlace: event != null && _canAssignPlace(event)
          ? () => _assignPlace(event)
          : null,
      onAddSubtask: task != null && _canAddSubtask(task)
          ? () => _addSubtask(task)
          : null,
      onBreakdown: task != null && _canAddSubtask(task)
          ? () => _breakDownTask(task)
          : null,
      reminderSet: _hasRecordReminder(record),
      onReminder: _recordReminderTarget(record) == null
          ? null
          : () => _editRecordReminder(record),
      onSchedule: _canScheduleTask(record)
          ? () => _openManualBlock(record)
          : null,
      onTimingHistory: task != null && _canSeeTaskTiming(task)
          ? () => _openTaskTiming(task)
          : null,
      onTrackActivity: _canTrackActivity(record)
          ? () => _openActualActivity(record)
          : null,
      onRemoveFutureBlocks: task != null && _canRemoveFutureBlocks(task)
          ? () => _removeFutureBlocks(task)
          : null,
    );
  }

  Widget _recordWorkspace({
    required bool mobile,
    required Widget list,
    Color surfaceColor = paper,
    Widget? details,
  }) => mobile
      ? list
      : _DesktopRecordWorkspace(
          list: list,
          details: details,
          surfaceColor: surfaceColor,
        );

  Widget _notesWorkspace({
    required bool mobile,
    required NotesPage list,
    Widget? details,
  }) => mobile ? list : _DesktopNotesWorkspace(list: list, details: details);
}

const _desktopRecordSplitWidth = 678.0;

double _desktopRecordCompanionWidth(double width) =>
    (width * .29).clamp(266.0, 328.0);

class _DesktopNotesWorkspace extends StatefulWidget {
  const _DesktopNotesWorkspace({required this.list, this.details});

  final NotesPage list;
  final Widget? details;

  @override
  State<_DesktopNotesWorkspace> createState() => _DesktopNotesWorkspaceState();
}

class _DesktopNotesWorkspaceState extends State<_DesktopNotesWorkspace>
    with SingleTickerProviderStateMixin {
  final _listFocus = FocusNode(canRequestFocus: false);
  final _editorFocus = FocusNode(canRequestFocus: false);
  FocusNode? _originatingFocus;
  bool _listHidden = false;
  bool _restoreListFocus = false;
  late final _transition = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 210),
    value: 1,
  );
  late final _editorOpacity = _transition.drive(
    CurveTween(curve: Curves.easeOut),
  );
  late final _listOpacity = _editorOpacity.drive(Tween(begin: .72, end: 1.0));
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final media = MediaQuery.of(context);
    _reduceMotion = media.disableAnimations || media.reduceMotion;
    if (_reduceMotion) _transition.value = 1;
  }

  @override
  void didUpdateWidget(_DesktopNotesWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedLayout =
        (oldWidget.details == null) != (widget.details == null);
    if (!changedLayout) return;
    if (widget.details != null) {
      if (_listFocus.hasFocus) {
        _originatingFocus = FocusManager.instance.primaryFocus;
      }
    } else {
      final origin = _originatingFocus;
      if (_restoreListFocus && origin != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.details == null &&
              origin.context?.mounted == true &&
              origin.canRequestFocus) {
            origin.requestFocus();
          }
        });
      }
      _originatingFocus = null;
      _restoreListFocus = false;
    }
    if (!_reduceMotion) _transition.forward(from: 0);
  }

  void _updateFocusForLayout(bool hiddenList) {
    if (_listHidden == hiddenList) return;
    _listHidden = hiddenList;
    if (!hiddenList) return;
    if (_listFocus.hasFocus) {
      _originatingFocus = FocusManager.instance.primaryFocus;
    }
    _restoreListFocus = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _listHidden && !_editorFocus.hasFocus) {
        _editorFocus.traversalDescendants.firstOrNull?.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _listFocus.dispose();
    _editorFocus.dispose();
    _transition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editor = widget.details;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final split = editor != null && width >= _desktopRecordSplitWidth;
        final companionWidth = _desktopRecordCompanionWidth(width);
        final hiddenList = editor != null && !split;
        _updateFocusForLayout(hiddenList);
        return ColoredBox(
          color: shell,
          child: Stack(
            children: [
              PositionedDirectional(
                end: 0,
                width: split ? companionWidth : width,
                top: 0,
                bottom: 0,
                // Keep one list mounted at its final position in either layout.
                child: Focus(
                  focusNode: _listFocus,
                  includeSemantics: false,
                  child: Offstage(
                    offstage: hiddenList,
                    child: ExcludeFocus(
                      excluding: hiddenList,
                      child: _Surface(
                        child: FadeTransition(
                          key: const ValueKey('desktop-note-list-reveal'),
                          opacity: editor == null
                              ? _listOpacity
                              : const AlwaysStoppedAnimation(1.0),
                          alwaysIncludeSemantics: true,
                          child: widget.list,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (editor != null)
                PositionedDirectional(
                  start: 0,
                  end: split ? companionWidth + 12 : 0,
                  top: 0,
                  bottom: 0,
                  child: Focus(
                    focusNode: _editorFocus,
                    includeSemantics: false,
                    child: _Surface(
                      child: FadeTransition(
                        key: const ValueKey('desktop-note-reveal'),
                        opacity: _editorOpacity,
                        alwaysIncludeSemantics: true,
                        child: editor,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _DesktopRecordWorkspace extends StatefulWidget {
  const _DesktopRecordWorkspace({
    required this.list,
    required this.surfaceColor,
    this.details,
  });

  final Widget list;
  final Widget? details;
  final Color surfaceColor;

  @override
  State<_DesktopRecordWorkspace> createState() =>
      _DesktopRecordWorkspaceState();
}

class _DesktopRecordWorkspaceState extends State<_DesktopRecordWorkspace> {
  final _detailFocus = FocusNode(canRequestFocus: false);

  @override
  void didUpdateWidget(_DesktopRecordWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.details != null || widget.details == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          Visibility.of(context) &&
          widget.details != null &&
          !_detailFocus.hasFocus) {
        _detailFocus.traversalDescendants.firstOrNull?.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _detailFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final details = widget.details;
    final surfaceColor = widget.surfaceColor;
    final open = details != null;
    final media = MediaQuery.of(context);
    final duration = media.disableAnimations || media.reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final split = open && width >= _desktopRecordSplitWidth;
        final companionWidth = _desktopRecordCompanionWidth(width);
        final hiddenList = open && !split;
        return ColoredBox(
          color: shell,
          child: Stack(
            children: [
              AnimatedPositionedDirectional(
                duration: duration,
                curve: Curves.easeInOutCubic,
                start: split
                    ? width - companionWidth
                    : hiddenList
                    ? width
                    : 0,
                width: split ? companionWidth : width,
                top: 0,
                bottom: 0,
                child: ExcludeFocus(
                  excluding: hiddenList,
                  child: ExcludeSemantics(
                    excluding: hiddenList,
                    child: IgnorePointer(
                      ignoring: hiddenList,
                      child: _Surface(color: surfaceColor, child: widget.list),
                    ),
                  ),
                ),
              ),
              AnimatedPositionedDirectional(
                duration: duration,
                curve: Curves.easeInOutCubic,
                start: 0,
                end: split ? companionWidth + 12 : 0,
                top: 0,
                bottom: 0,
                child: Focus(
                  focusNode: _detailFocus,
                  includeSemantics: false,
                  child: AnimatedSwitcher(
                    duration: duration,
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: Offset(
                            Directionality.of(context) == TextDirection.ltr
                                ? -.04
                                : .04,
                            0,
                          ),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    layoutBuilder: (current, previous) => Stack(
                      fit: StackFit.expand,
                      children: [
                        for (final child in previous)
                          ExcludeFocus(
                            child: ExcludeSemantics(
                              child: IgnorePointer(child: child),
                            ),
                          ),
                        ?current,
                      ],
                    ),
                    child: open
                        ? _Surface(
                            key: const ValueKey('desktop-record-detail'),
                            color: surfaceColor,
                            child: details,
                          )
                        : null,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
