import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'appearance/appearance.dart' show readableTint;
import 'calendar_page.dart';
import 'capture/calendar_entry_timing.dart';
import 'capture/capture_review_sheet.dart' show CaptureReviewRequest;
import 'capture/task_category_hint.dart';
import 'capture/typed_calendar_series.dart';
import 'capture_text.dart';
import 'categories/category_palette.dart';
import 'list_pages.dart';
import 'record_editor.dart' show RecordKind;
import 'ui_theme.dart'
    show accent, ink, line, muted, paper, raisedPaper, softAccent;
import 'workspace_data.dart' show spaceColors, spaceName;

class QuickCapture extends StatefulWidget {
  const QuickCapture({
    required this.date,
    required this.kind,
    this.initialCategory,
    this.initialTaskCategory,
    this.initialTaskDate,
    this.initialText = '',
    this.lockKind = false,
    this.noteToSelf = false,
    this.allowReview = false,
    this.allowVoice = false,
    this.askLabel,
    this.mealAction,
    this.categories = const {},
    this.onSave,
    this.onNoteDraftChanged,
    super.key,
  });

  final DateTime date;
  final RecordKind kind;
  final String? initialCategory;
  final String? initialTaskCategory;
  final DateTime? initialTaskDate;
  final String initialText;
  final bool lockKind;
  final bool noteToSelf;
  final bool allowReview;
  final bool allowVoice;
  final String? askLabel;
  final QuickCaptureMealAction? mealAction;
  final Map<String, String> categories;

  /// Returns a visible error while keeping the capture open, or null when saved.
  final Future<String?> Function(Object record)? onSave;

  /// Checkpoints a draft with the same identity as the eventual captured note.
  final Future<bool> Function(NoteItem? draft)? onNoteDraftChanged;

  @override
  State<QuickCapture> createState() => _QuickCaptureState();
}

enum _CaptureStep { text, start, end }

enum QuickCaptureMealAction { photo, log }

class VoiceCaptureRequest {
  const VoiceCaptureRequest(this.text);

  final String text;
}

class QuickCaptureChatRequest {
  const QuickCaptureChatRequest(this.text);

  final String text;
}

class _QuickCaptureState extends State<QuickCapture> {
  late final _text = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.initialText,
      selection: TextSelection.collapsed(offset: widget.initialText.length),
    ),
  );
  final _fieldFocus = {
    for (final kind in RecordKind.values)
      (kind, _CaptureStep.text): FocusNode(),
    (RecordKind.event, _CaptureStep.start): FocusNode(),
    (RecordKind.event, _CaptureStep.end): FocusNode(),
  };
  late final _inputFormatters = [
    TextInputFormatter.withFunction(
      (previous, next) => _busy ? previous : next,
    ),
  ];
  final _openedAt = DateTime.now();
  late final _recordId = _newCaptureId();
  late RecordKind _kind = widget.noteToSelf ? RecordKind.note : widget.kind;
  _CaptureStep _step = _CaptureStep.text;
  _EventDraft? _event;
  String? _error;
  String _eventText = '';
  bool _finished = false;
  bool _saving = false;
  bool _closing = false;
  bool _confirmDiscard = false;
  String? _saveError;
  Object? _pendingRecord;
  Future<bool>? _noteCheckpoint;
  String? _selectedCategory;
  bool _categoryChosen = false;

  @override
  void dispose() {
    _text.dispose();
    for (final node in _fieldFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  String? get _noteCategory =>
      _categoryChosen ? _selectedCategory : widget.initialCategory;
  Iterable<String> get _categoryIds =>
      widget.categories.isNotEmpty ||
          WorkspaceCategoryPalette.maybeOf(context) != null
      ? widget.categories.keys
      : spaceColors.keys;

  CaptureCategoryTarget _readCategoryTarget(String input) {
    if (!input.contains('/')) {
      return (text: input, category: null, ambiguous: false);
    }
    final palette = WorkspaceCategoryPalette.maybeOf(context);
    final ids = _categoryIds;
    return parseCaptureCategoryTarget(
      input,
      {
        '': 'General',
        for (final id in ids) id: widget.categories[id] ?? spaceName(id),
      },
      paths: {
        if (palette != null)
          for (final id in ids) id: palette.pathLabelFor(id),
      },
    );
  }

  String? get _typedCategory => switch (_kind) {
    RecordKind.note => null,
    RecordKind.event when _step != _CaptureStep.text => _event?.typedCategory,
    _ => _readCategoryTarget(_text.text).category,
  };

  String get _category => _categoryChosen
      ? _selectedCategory ?? ''
      : _typedCategory ??
            (_kind == RecordKind.task
                ? taskCategoryHint(_text.text, {..._categoryIds})
                : null) ??
            (_kind == RecordKind.task ? widget.initialTaskCategory : null) ??
            _noteCategory ??
            (_categoryIds.contains('personal') ? 'personal' : '');

  EventCaptureText _parseEvent(String input) =>
      parseTypedCalendarEvent(input, date: widget.date, now: _openedAt);

  TaskCaptureText _parseTask(String input) =>
      parseTaskCapture(input, date: widget.date, now: _openedAt);

  void _setError(String message) {
    setState(() => _error = message);
    _focus.requestFocus();
  }

  void _changeKind(RecordKind kind) {
    if (_kind == kind || _busy) return;
    final leavingNote = _kind == RecordKind.note;
    setState(() {
      if (_step != _CaptureStep.text) _restoreEventText();
      _kind = kind;
      _clearSubmission();
    });
    _checkpointNote(leavingNote: leavingNote);
    _focus.requestFocus();
  }

  bool get _busy => _saving || _closing;

  FocusNode get _focus => _fieldFocus[(_kind, _step)]!;

  bool get _hasNoteDraft =>
      widget.onNoteDraftChanged != null &&
      _kind == RecordKind.note &&
      _text.text.trim().isNotEmpty;

  void _clearSubmission() {
    _pendingRecord = null;
    _saveError = null;
    _error = null;
  }

  NoteItem _note(String input) {
    final split = input.indexOf('\n');
    return NoteItem(
      id: _recordId,
      title: split < 0 ? input : input.substring(0, split).trim(),
      body: split < 0 ? '' : input.substring(split + 1).trim(),
      updated: DateTime.now(),
      category: _noteCategory,
      noteToSelf: widget.noteToSelf,
    );
  }

  Future<bool> _writeNoteDraft(NoteItem? note) async {
    try {
      return await widget.onNoteDraftChanged?.call(note) ?? true;
    } on Object {
      return false;
    }
  }

  void _checkpointNote({bool leavingNote = false}) {
    if (widget.onNoteDraftChanged == null ||
        (_kind != RecordKind.note && !leavingNote)) {
      return;
    }
    final text = _text.text.trim();
    _noteCheckpoint = _writeNoteDraft(
      _kind == RecordKind.note && text.isNotEmpty ? _note(text) : null,
    );
  }

  void _textChanged(String _) {
    setState(() {
      _clearSubmission();
      if (_step == _CaptureStep.text) _event = null;
    });
    _checkpointNote();
  }

  void _restoreEventText() {
    _step = _CaptureStep.text;
    _event = null;
    _clearSubmission();
    _text.value = TextEditingValue(
      text: _eventText,
      selection: TextSelection.collapsed(offset: _eventText.length),
    );
  }

  void _ask(_CaptureStep step) {
    setState(() {
      _step = step;
      _error = null;
      _text.clear();
    });
    _focus.requestFocus();
  }

  void _pop([Object? result]) {
    _finished = true;
    Navigator.of(context).pop(result);
  }

  void _finish(Object record) {
    if (_finished || _busy) return;
    final save = widget.onSave;
    if (save == null ||
        record is CaptureReviewRequest ||
        record is VoiceCaptureRequest ||
        record is QuickCaptureChatRequest ||
        record is QuickCaptureMealAction) {
      _pop(record);
    } else {
      unawaited(_save(record, save));
    }
  }

  Future<void> _save(
    Object record,
    Future<String?> Function(Object) save,
  ) async {
    setState(() {
      _saving = true;
      _pendingRecord = record;
      _saveError = null;
    });
    String? failure;
    try {
      failure = await save(record);
    } on Object {
      failure = 'The capture could not be saved. Your text is still here.';
    }
    if (!mounted) return;
    if (failure != null) {
      setState(() {
        _saveError = failure;
        _saving = false;
        _confirmDiscard = true;
      });
      _focus.requestFocus();
      return;
    }
    if (record is NoteItem) await _writeNoteDraft(null);
    if (mounted) _pop(record);
  }

  Future<void> _requestClose() async {
    if (_finished || _busy) return;
    if (!_confirmDiscard && _noteCheckpoint == null) {
      _pop();
      return;
    }
    setState(() => _closing = true);
    if (!_confirmDiscard) {
      var saved = await _noteCheckpoint ?? true;
      if (!saved && mounted) {
        saved = await _writeNoteDraft(
          _hasNoteDraft ? _note(_text.text.trim()) : null,
        );
      }
      if (!mounted) return;
      if (saved) {
        _pop();
      } else {
        setState(() {
          _closing = false;
          _confirmDiscard = true;
          _saveError =
              'The draft could not be updated. Your text is still here.';
        });
      }
      return;
    }
    final discarded = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        scrollable: true,
        title: const Text('Discard this capture?'),
        content: const Text(
          'These changes have not been added to your workspace.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Discard capture'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (discarded == true) {
      final cleared = _noteCheckpoint == null || await _writeNoteDraft(null);
      if (!mounted) return;
      if (cleared) {
        _pop();
      } else {
        setState(() {
          _closing = false;
          _saveError = 'The saved draft could not be cleared. Try again.';
        });
      }
    } else {
      setState(() => _closing = false);
      _focus.requestFocus();
    }
  }

  void _submit() {
    if (_finished || _busy) return;
    if (_pendingRecord case final pending?) {
      _finish(pending);
      return;
    }
    final input = _text.text.trim();
    if (_step != _CaptureStep.text) {
      _submitEventAnswer(input);
      return;
    }
    if (input.isEmpty) {
      _setError('Enter a ${_kind.name}.');
      return;
    }
    final target = _kind == RecordKind.note ? null : _readCategoryTarget(input);
    if (target?.ambiguous == true && !_categoryChosen) {
      _setError('Choose a category, or type its full path after the slash.');
      return;
    }
    switch (_kind) {
      case RecordKind.task:
        final task = _parseTask(target!.text);
        if (task.error case final error?) {
          _setError(error);
          return;
        }
        if (task.title.isEmpty) {
          _setError('Enter a task name.');
          return;
        }
        _finish(
          TaskItem(
            id: _recordId,
            title: task.title,
            category: _category,
            date: task.dueDate ?? widget.initialTaskDate,
            dueAt: task.dueAt,
            schedulingHold: taskSchedulingHoldHint(task.title),
            done: false,
          ),
        );
      case RecordKind.event:
        final parsed = _parseEvent(target!.text);
        if (parsed.error case final error?) {
          _setError(error);
          return;
        }
        if (parsed.title.isEmpty) {
          _setError('Enter an event name.');
          return;
        }
        _eventText = _text.text;
        _event = _EventDraft(parsed, typedCategory: target.category);
        _advanceEvent();
      case RecordKind.note:
        _finish(_note(input));
    }
  }

  void _submitEventAnswer(String input) {
    final event = _event!;
    switch (_step) {
      case _CaptureStep.text:
        return;
      case _CaptureStep.start:
        if (input.toLowerCase() == 'all day') {
          _useAllDay();
          return;
        }
        final start = parseCaptureTime(input, date: event.date);
        if (start == null) {
          _setError('Enter a time such as 9am or 14:30.');
          return;
        }
        event.start = start;
        event.end ??= event.duration == null
            ? null
            : start.add(event.duration!);
        _advanceEvent();
      case _CaptureStep.end:
        final overnight = RegExp(r'\s+next day$', caseSensitive: false);
        final nextDay = overnight.hasMatch(input);
        final start = event.start!;
        final date = nextDay ? DateUtils.addDaysToDate(start, 1) : start;
        final end = parseCaptureTime(
          input.replaceFirst(overnight, ''),
          date: date,
        );
        if (end == null) {
          _setError('Enter a time such as 10am or 15:30.');
          return;
        }
        if (!end.isAfter(start)) {
          _setError(
            'End time must be after the start. Add “next day” for an overnight event.',
          );
          return;
        }
        event.end = end;
        _advanceEvent();
    }
  }

  void _useAllDay() {
    if (_busy) return;
    _event!.allDay = true;
    _advanceEvent();
  }

  void _useHour() {
    if (_busy) return;
    final event = _event!;
    event.end = event.start!.add(const Duration(hours: 1));
    _advanceEvent();
  }

  void _advanceEvent() {
    final event = _event!;
    if (!event.allDay && event.start == null) {
      _ask(_CaptureStep.start);
      return;
    }
    if (!event.allDay && event.end == null) {
      _ask(_CaptureStep.end);
      return;
    }
    final original = CalendarEvent(
      id: _recordId,
      title: event.title,
      start: event.allDay ? event.date : event.start!,
      end: event.allDay ? DateUtils.addDaysToDate(event.date, 1) : event.end!,
      category: _category,
      allDay: event.allDay,
      location: event.location,
    );
    final weekday = event.repeatWeekday;
    _finish(
      weekday == null
          ? original
          : TypedCalendarSeries(
              original: original,
              weekday: weekday,
              zone: event.zone,
            ),
    );
  }

  String _formatDate(DateTime date) =>
      MaterialLocalizations.of(context).formatMediumDate(date);

  String _formatTime(DateTime time) =>
      MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(time),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );

  String _eventSummary(_EventDraft event) {
    DateTime? wall(DateTime? instant) =>
        instant == null ? null : event.zone?.wallAt(instant) ?? instant;
    final start = wall(event.start);
    final end = wall(event.end);
    final weekday = event.repeatWeekday;
    return [
      if (weekday == null)
        _formatDate(event.date)
      else ...[
        'Every ${calendarWeekdayLabel(weekday)}',
        'Starts ${MaterialLocalizations.of(context).formatShortMonthDay(event.date)}',
      ],
      if (event.allDay)
        'All day'
      else if (start != null)
        end == null
            ? _formatTime(start)
            : '${_formatTime(start)}–'
                  '${DateUtils.isSameDay(start, end) ? '' : '${_formatDate(end)}, '}${_formatTime(end)}',
      ?event.zone?.id,
      ?event.location,
    ].join(' · ');
  }

  String? get _label => switch (_step) {
    _CaptureStep.start => 'Start time',
    _CaptureStep.end => 'End time',
    _CaptureStep.text => null,
  };

  String get _hint => switch (_step) {
    _CaptureStep.start => 'e.g. 9am',
    _CaptureStep.end => 'e.g. 10am',
    _CaptureStep.text => switch (_kind) {
      RecordKind.task => 'What needs doing?',
      RecordKind.event => 'Coffee tomorrow, 10–11am',
      RecordKind.note =>
        widget.noteToSelf ? 'What’s on your mind?' : 'Write a note…',
    },
  };

  Widget _kindSelector() {
    final labelStyle = Theme.of(context).textTheme.labelLarge
        ?.copyWith(fontWeight: FontWeight.w600);
    const options = {
      RecordKind.task: 'Task',
      RecordKind.event: 'Event',
      RecordKind.note: 'Note',
    };
    return Wrap(
      spacing: 2,
      children: [
        for (final option in options.entries)
          Semantics(
            selected: _kind == option.key,
            child: TextButton(
              onPressed: _busy ? null : () => _changeKind(option.key),
              style: TextButton.styleFrom(
                foregroundColor: _kind == option.key ? accent : muted,
                backgroundColor: _kind == option.key ? softAccent : null,
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
                textStyle: labelStyle,
              ),
              child: Text(
                option.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
    );
  }

  Widget _categoryChoice() {
    final current = _kind == RecordKind.note ? _noteCategory : _category;
    final catalog = WorkspaceCategoryPalette.of(context);
    final activeIds = _categoryIds;
    final label = widget.categories[current] ?? catalog.labelFor(current);
    final tint = current == null || current.isEmpty
        ? muted
        : WorkspaceCategoryPalette.colorFor(context, current);
    Widget button(VoidCallback onPressed) => Tooltip(
      message: 'Choose category',
      child: TextButton.icon(
        onPressed: _busy ? null : onPressed,
        icon: const Icon(Icons.expand_more_rounded, size: 16),
        iconAlignment: IconAlignment.end,
        label: Text(label, overflow: TextOverflow.ellipsis),
        style: TextButton.styleFrom(
          foregroundColor: readableTint(tint, surface: paper, foreground: ink),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
      ),
    );
    if (activeIds.length > 8 ||
        catalog.categories.any((entry) => entry.parentId != null)) {
      return button(() async {
        final selected = await showWorkspaceCategoryPicker(
          context,
          categories: catalog,
          selectedId: current,
        );
        if (mounted && selected != null) _chooseCategory(selected);
      });
    }
    return MenuAnchor(
      builder: (_, controller, _) => button(
        () => controller.isOpen ? controller.close() : controller.open(),
      ),
      menuChildren: [
        MenuItemButton(
          onPressed: () => _chooseCategory(''),
          child: const Text('General'),
        ),
        for (final category in activeIds)
          MenuItemButton(
            onPressed: () => _chooseCategory(category),
            leadingIcon: Icon(
              Icons.circle,
              color: WorkspaceCategoryPalette.colorFor(context, category),
              size: 8,
            ),
            trailingIcon: current == category
                ? const Icon(Icons.check_rounded, size: 17)
                : null,
            child: Text(widget.categories[category] ?? spaceName(category)),
          ),
      ],
    );
  }

  void _chooseCategory(String? category) {
    if (_busy) return;
    setState(() {
      _categoryChosen = true;
      _selectedCategory = category?.isEmpty == true ? null : category;
      _clearSubmission();
    });
    _checkpointNote();
    _focus.requestFocus();
  }

  Widget _bar(String action, {required bool compactKeyboard}) {
    final multiline = _kind == RecordKind.note;
    final radius = BorderRadius.circular(14);
    return TextFormField(
      // Give each prompt its own input connection so it receives keyboard
      // and accessibility edits as soon as its field takes focus.
      key: ObjectKey(_focus),
      controller: _text,
      focusNode: _focus,
      autofocus: true,
      // Keep the same platform input connection through save and dismissal.
      inputFormatters: _inputFormatters,
      maxLines: multiline ? (compactKeyboard ? 2 : 4) : 1,
      minLines: 1,
      // Web's "done" action restarts the browser connection even when
      // validation keeps this same prompt open for correction.
      textInputAction: multiline
          ? TextInputAction.newline
          : kIsWeb
          ? TextInputAction.unspecified
          : TextInputAction.done,
      keyboardType: multiline ? TextInputType.multiline : TextInputType.text,
      textCapitalization: _step == _CaptureStep.text
          ? TextCapitalization.sentences
          : TextCapitalization.none,
      autocorrect: _step == _CaptureStep.text,
      onEditingComplete: () {},
      onFieldSubmitted: multiline ? null : (_) => _submit(),
      onChanged: _textChanged,
      style: const TextStyle(color: ink, fontSize: 16),
      decoration: InputDecoration(
        labelText: _label,
        hintText: _hint,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        labelStyle: const TextStyle(color: muted),
        floatingLabelStyle: const TextStyle(color: accent),
        hintStyle: const TextStyle(color: muted, fontSize: 14),
        contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 13, 7, 13),
        filled: true,
        fillColor: raisedPaper,
        border: OutlineInputBorder(borderRadius: radius),
        enabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: const BorderSide(color: line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: const BorderSide(color: accent, width: 1.5),
        ),
        suffixIcon: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 5, 5, 5),
          child: Semantics(
            label: action,
            button: true,
            enabled: !_busy,
            excludeSemantics: true,
            onTap: _busy ? null : _submit,
            child: IconButton.filled(
              tooltip: action,
              style: IconButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
                minimumSize: const Size.square(44),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
              onPressed: _busy ? null : _submit,
              icon: Icon(
                action == 'Next'
                    ? Icons.arrow_forward_rounded
                    : Icons.arrow_upward_rounded,
                size: 20,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget? _stepShortcut() {
    return switch (_step) {
      _CaptureStep.text => null,
      _CaptureStep.start => TextButton(
        onPressed: _busy ? null : _useAllDay,
        child: const Text('All day'),
      ),
      _CaptureStep.end => TextButton(
        onPressed: _busy ? null : _useHour,
        child: const Text('Use 1 hour'),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width;
    final mobile = width < 720;
    final keyboardInset = mobile
        ? MediaQuery.viewInsetsOf(context).bottom
        : 0.0;
    final compactKeyboard =
        keyboardInset > 0 && size.height - keyboardInset < 220;
    final horizontalPadding = width < 360 ? 14.0 : (mobile ? 18.0 : 21.0);
    final input = _text.text.trim();
    final titleInput = _kind == RecordKind.note
        ? input
        : _readCategoryTarget(input).text;
    final event =
        _event ??
        (_kind == RecordKind.event && titleInput.isNotEmpty
            ? _EventDraft(_parseEvent(titleInput))
            : null);
    final task = _kind == RecordKind.task && titleInput.isNotEmpty
        ? _parseTask(titleInput)
        : null;
    final dueAt = task?.dueAt;
    final dueDate = task == null || task.error != null
        ? null
        : task.dueDate ?? widget.initialTaskDate;
    final summary = event != null
        ? _eventSummary(event)
        : [
            if (dueDate != null) 'Due ${_formatDate(dueDate)}',
            if (dueAt != null) _formatTime(dueAt.toLocal()),
          ].join(' · ');
    final parsedTitle = event?.title ?? task?.title;
    final showTitle =
        parsedTitle != null && parsedTitle.isNotEmpty && parsedTitle != input;
    final submitAction = event?.repeatWeekday != null
        ? 'Add repeating event'
        : _kind == RecordKind.event &&
              switch (_step) {
                _CaptureStep.text =>
                  event != null &&
                      !event.allDay &&
                      (event.start == null || event.end == null),
                _CaptureStep.start =>
                  event?.duration == null && event?.end == null,
                _CaptureStep.end => false,
              }
        ? 'Next'
        : 'Add ${_kind.name}';
    final action = _pendingRecord != null && _saveError != null
        ? 'Retry saving capture'
        : submitAction;
    final stepShortcut = _stepShortcut();
    final showCaptureActions = mobile && _step == _CaptureStep.text;
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!showCaptureActions &&
            widget.allowVoice &&
            _step == _CaptureStep.text)
          IconButton(
            tooltip: 'Record voice',
            onPressed: _busy
                ? null
                : () => _finish(VoiceCaptureRequest(_text.text)),
            icon: const Icon(Icons.mic_none_rounded, color: muted),
          ),
        if (!showCaptureActions &&
            widget.allowReview &&
            _step == _CaptureStep.text)
          IconButton(
            tooltip: 'Open capture review',
            onPressed: _busy
                ? null
                : () => _finish(CaptureReviewRequest(_text.text)),
            icon: const Icon(Icons.playlist_add_rounded, color: muted),
          ),
        IconButton(
          tooltip: 'Close',
          onPressed: _busy ? null : _requestClose,
          icon: const Icon(Icons.close_rounded, color: muted, size: 19),
        ),
      ],
    );
    final mealAction = widget.mealAction;
    final captureActions =
        showCaptureActions &&
            (widget.allowVoice ||
                widget.allowReview ||
                mealAction != null ||
                widget.askLabel != null)
        ? Wrap(
            spacing: 4,
            children: [
              if (widget.askLabel case final label?)
                _captureAction(
                  label: label,
                  icon: Icons.chat_bubble_outline_rounded,
                  onPressed: () => _finish(QuickCaptureChatRequest(_text.text)),
                ),
              if (widget.allowVoice)
                _captureAction(
                  label: 'Voice note',
                  tooltip: 'Record voice',
                  icon: Icons.mic_none_rounded,
                  onPressed: () => _finish(VoiceCaptureRequest(_text.text)),
                ),
              if (widget.allowReview)
                _captureAction(
                  label: 'Saved drafts',
                  tooltip: 'Open capture review',
                  icon: Icons.inbox_outlined,
                  onPressed: () => _finish(CaptureReviewRequest(_text.text)),
                ),
              if (mealAction != null)
                _captureAction(
                  label: mealAction == QuickCaptureMealAction.photo
                      ? 'Meal photo'
                      : 'Meal log',
                  icon: mealAction == QuickCaptureMealAction.photo
                      ? Icons.add_a_photo_outlined
                      : Icons.restaurant_outlined,
                  onPressed: input.isEmpty ? () => _finish(mealAction) : null,
                ),
            ],
          )
        : null;
    final header = widget.noteToSelf || widget.lockKind
        ? Row(
            children: [
              Expanded(
                child: Text(
                  widget.noteToSelf
                      ? 'Note to self'
                      : '${spaceName(_kind.name)} draft',
                  style: const TextStyle(
                    color: ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.25,
                  ),
                ),
              ),
              actions,
            ],
          )
        : OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.end,
            overflowSpacing: 3,
            children: [_kindSelector(), actions],
          );
    final field = _bar(action, compactKeyboard: compactKeyboard);
    final stepActions = stepShortcut == null
        ? null
        : Wrap(
            spacing: 8,
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: _busy
                    ? null
                    : () {
                        setState(_restoreEventText);
                        _focus.requestFocus();
                      },
                child: const Text('Edit event text'),
              ),
              stepShortcut,
            ],
          );
    final content = AnimatedPadding(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      padding: EdgeInsets.only(bottom: keyboardInset),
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
              constraints: const BoxConstraints(maxWidth: 525),
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape):
                      _requestClose,
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    control: true,
                  ): _submit,
                  const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                      _submit,
                },
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    8,
                    horizontalPadding,
                    16,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (compactKeyboard) ...[
                        field,
                        const SizedBox(height: 9),
                        ?stepActions,
                      ],
                      header,
                      if (!compactKeyboard) ...[
                        const SizedBox(height: 9),
                        field,
                      ],
                      ?captureActions,
                      if (_saving) ...[
                        const SizedBox(height: 7),
                        const LinearProgressIndicator(
                          semanticsLabel: 'Saving capture',
                          minHeight: 2,
                        ),
                      ],
                      if (input.isNotEmpty || event != null) ...[
                        const SizedBox(height: 9),
                        if (showTitle)
                          Text(
                            parsedTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        Wrap(
                          spacing: 9,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (summary.isNotEmpty)
                              Text(
                                summary,
                                style: const TextStyle(color: muted),
                              ),
                            _categoryChoice(),
                          ],
                        ),
                      ],
                      if ((_saveError ?? _error) case final error?) ...[
                        const SizedBox(height: 8),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            error,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                      if (!compactKeyboard) ?stepActions,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return PopScope<Object?>(
      canPop: !_busy && !_confirmDiscard && _noteCheckpoint == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) unawaited(_requestClose());
      },
      child: content,
    );
  }

  Widget _captureAction({
    required String label,
    required IconData icon,
    String? tooltip,
    VoidCallback? onPressed,
  }) {
    final button = TextButton.icon(
      onPressed: _busy ? null : onPressed,
      icon: Icon(icon, size: 17),
      label: Text(label),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 7),
      ),
    );
    return tooltip == null
        ? button
        : Tooltip(
            message: tooltip,
            triggerMode: TooltipTriggerMode.manual,
            child: button,
          );
  }
}

String _newCaptureId() {
  final random = Random.secure();
  final bytes = List.generate(18, (_) => random.nextInt(256));
  return 'capture-${base64UrlEncode(bytes)}';
}

class _EventDraft {
  _EventDraft(EventCaptureText parsed, {this.typedCategory})
    : title = parsed.title,
      date = parsed.date,
      start = parsed.start,
      end = parsed.end,
      duration = parsed.duration,
      allDay = parsed.allDay,
      repeatWeekday = parsed.repeatWeekday,
      zone = parsed.zone,
      location = parsed.location;

  final String title;
  final DateTime date;
  final Duration? duration;
  final String? location;
  final String? typedCategory;
  final int? repeatWeekday;
  final CalendarEntryZone? zone;
  bool allDay;
  DateTime? start;
  DateTime? end;
}
