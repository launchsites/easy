import 'package:material_ui/material_ui.dart';

import '../categories/category_palette.dart';
import '../gym_session.dart';
import '../ui_theme.dart';
import 'calendar_entry_timing.dart';
import 'capture_archive.dart';
import 'capture_interpreter.dart';
import 'local_transcriber.dart';
import 'task_category_hint.dart';

class CaptureReviewRequest {
  const CaptureReviewRequest(this.text);

  final String text;
}

class CaptureReviewVoiceRequest {
  const CaptureReviewVoiceRequest(this.text);

  final String text;
}

typedef ReviewCaptureText = Future<CaptureReview> Function({
  String? draftId,
  required String text,
});
typedef ApplyCaptureItems = Future<String?> Function(
  CaptureReview,
  List<CaptureProposal>,
  Map<CaptureProposal, CaptureWorkoutSelection>,
);
typedef CaptureWorkoutPreview = ({
  GymWorkoutCaptureDraft? draft,
  String detail,
  bool requiresNoteSelection,
});
typedef CaptureWorkoutSelection = ({
  GymWorkoutCaptureDraft draft,
  bool markExplicitCompletion,
});
typedef ReviewCaptureWithAi =
    Future<
      ({CaptureArchiveEntry? draft, CaptureReview? review, String? message})
    >
    Function(BuildContext context, {String? draftId, required String text});
typedef TranscribeCapture = Future<CaptureArchiveEntry> Function(
  CaptureArchiveEntry,
);

class CaptureReviewSheet extends StatefulWidget {
  const CaptureReviewSheet({
    required this.initialText,
    required this.drafts,
    required this.onReview,
    required this.onApply,
    this.initialDraft,
    this.onPlayDraft,
    this.onAiReview,
    this.onCancelAi,
    this.onTranscribe,
    this.onSetupLocalTranscription,
    this.onCancelTranscription,
    this.onCloudTranscribe,
    this.onCancelCloudTranscription,
    this.defaultTaskDate,
    this.defaultCategory,
    this.onInspectWorkout,
    this.offerVoice = false,
    this.showSavedCaptures = false,
    this.autoProcessVoice = false,
    this.useAiByDefault = false,
    this.disabledKinds = const {},
    super.key,
  });

  final String initialText;
  final List<CaptureArchiveEntry> drafts;
  final ReviewCaptureText onReview;
  final ApplyCaptureItems onApply;
  final CaptureArchiveEntry? initialDraft;
  final Future<void> Function(CaptureArchiveEntry)? onPlayDraft;
  final ReviewCaptureWithAi? onAiReview;
  final VoidCallback? onCancelAi;
  final TranscribeCapture? onTranscribe;
  final Future<TranscribeCapture?> Function()? onSetupLocalTranscription;
  final VoidCallback? onCancelTranscription;
  final Future<({CaptureArchiveEntry? draft, String? message})> Function(
    BuildContext context,
    CaptureArchiveEntry draft,
  )?
  onCloudTranscribe;
  final VoidCallback? onCancelCloudTranscription;
  final DateTime? Function(DateTime)? defaultTaskDate;
  final String? Function(CaptureProposal)? defaultCategory;
  final CaptureWorkoutPreview? Function(CaptureReview, CaptureProposal)?
  onInspectWorkout;
  final Set<CaptureIntentKind> disabledKinds;
  final bool offerVoice;
  final bool showSavedCaptures;

  /// Starts transcription when opening a newly saved recording.
  final bool autoProcessVoice;
  final bool useAiByDefault;

  @override
  State<CaptureReviewSheet> createState() => _CaptureReviewSheetState();
}

class _CaptureReviewSheetState extends State<CaptureReviewSheet> {
  late final _controller = TextEditingController(text: widget.initialText);
  CaptureReview? _review;
  CaptureArchiveEntry? _selectedDraft;
  int _draftLimit = 10;
  int _savedLimit = 10;
  String? _error;
  var _working = false;
  var _usingAi = false;
  var _transcribing = false;
  var _transcriptionCancelled = false;
  late var _transcribeLocally = widget.onTranscribe;
  VoidCallback? _stopTranscription;
  final _selected = <CaptureProposal>{};
  var _workouts = <CaptureProposal, CaptureWorkoutPreview>{};
  final _completedWorkouts = <CaptureProposal>{};

  @override
  void initState() {
    super.initState();
    _selectedDraft = widget.initialDraft;
    if (!widget.autoProcessVoice || _selectedDraft?.audio == null) return;
    final useCloud = _transcribeLocally == null;
    if (useCloud && widget.onCloudTranscribe == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _transcribe(cloud: useCloud);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _reviewText({bool useAi = false}) async {
    final text = _controller.text.trim();
    if (_working || text.isEmpty) return;
    setState(() {
      _working = true;
      _usingAi = useAi;
      _error = null;
    });
    FocusScope.of(context).unfocus();
    try {
      final id = _selectedDraft?.id;
      final result = useAi && widget.onAiReview != null
          ? await widget.onAiReview!(context, draftId: id, text: text)
          : (
              draft: null,
              review: await widget.onReview(draftId: id, text: text),
              message: null,
            );
      if (!mounted) return;
      final review = result.review;
      if (review == null) {
        setState(() {
          _selectedDraft = result.draft ?? _selectedDraft;
          _error = result.message;
        });
        return;
      }
      setState(() {
        _error = result.message;
        final old = _selectedDraft;
        _selectedDraft =
            result.draft ??
            CaptureArchiveEntry(
              id: review.input.id,
              text: text,
              capturedAt: old?.capturedAt ?? review.input.context.anchor,
              revision: review.input.revision,
              audio: old?.audio,
              voiceTranscript:
                  review.input.voiceTranscript && old?.audio != null,
            );
        _review = review;
        _workouts = {
          if (widget.onInspectWorkout case final inspect?)
            for (final proposal in review.proposals)
              if (proposal.isReady &&
                  !widget.disabledKinds.contains(proposal.draft.kind))
                proposal: ?inspect(review, proposal),
        };
        _completedWorkouts.clear();
        _selected
          ..clear()
          ..addAll(
            review.proposals.where(
              (proposal) =>
                  proposal.isReady &&
                  !proposal.requiresManualSelection &&
                  _workouts[proposal]?.requiresNoteSelection != true &&
                  !widget.disabledKinds.contains(proposal.draft.kind),
            ),
          );
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'This capture could not be saved.');
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _usingAi = false;
        });
      }
    }
  }

  Future<void> _addSelected() async {
    final review = _review;
    if (_working || review == null || _selected.isEmpty) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final selected = review.proposals.where(_selected.contains).toList();
      final error = await widget.onApply(review, selected, {
        for (final proposal in selected)
          if (_workouts[proposal]?.draft case final draft?)
            proposal: (
              draft: draft,
              markExplicitCompletion: _completedWorkouts.contains(proposal),
            ),
      });
      if (!mounted) return;
      if (error == null) {
        Navigator.pop(context);
      } else {
        setState(() => _error = error);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The selected items could not be saved.');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _clearReview() {
    setState(() {
      _review = null;
      _error = null;
      _selected.clear();
      _workouts.clear();
      _completedWorkouts.clear();
    });
  }

  Future<void> _showSavedCapture(CaptureArchiveEntry entry) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Saved capture'),
      scrollable: true,
      content: entry.text.isEmpty
          ? const Text('No transcript')
          : SelectionArea(child: Text(entry.text)),
      actions: [
        if (widget.onPlayDraft case final play? when entry.audio != null)
          TextButton.icon(
            onPressed: () => play(entry),
            icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
            label: const Text('Play recording'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  Future<void> _setupLocalTranscription() async {
    final setup = widget.onSetupLocalTranscription;
    if (_working || setup == null) return;
    setState(() => _working = true);
    try {
      final transcribe = await setup();
      if (mounted && transcribe != null) {
        _transcribeLocally = transcribe;
        _error = null;
      }
    } catch (_) {
      if (mounted) _error = 'Local transcription setup could not be opened.';
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _transcribe({bool cloud = false}) async {
    final draft = _selectedDraft;
    if (_working ||
        draft == null ||
        draft.applied ||
        draft.audio == null ||
        (cloud
            ? widget.onCloudTranscribe == null
            : _transcribeLocally == null)) {
      return;
    }
    // The transcript is separate from any text already entered by the user.
    if (_controller.text.trim().isNotEmpty) return;
    setState(() {
      _working = true;
      _transcribing = true;
      _transcriptionCancelled = false;
      _stopTranscription = cloud
          ? widget.onCancelCloudTranscription
          : widget.onCancelTranscription;
      _error = null;
    });
    var transcribed = false;
    try {
      final result = cloud
          ? await widget.onCloudTranscribe!(context, draft)
          : (draft: await _transcribeLocally!(draft), message: null);
      if (!mounted) return;
      setState(() {
        if (!_transcriptionCancelled) _error = result.message;
        if (result.draft case final transcript?) {
          _selectedDraft = transcript;
          _controller.text = transcript.text;
          transcribed = transcript.text.trim().isNotEmpty;
        }
      });
    } on LocalTranscriptionSetupException catch (error) {
      if (mounted) {
        setState(() {
          _transcribeLocally = null;
          _error = error.message;
        });
      }
    } catch (_) {
      if (mounted && !_transcriptionCancelled) {
        setState(
          () =>
              _error = 'The recording is saved. Transcription did not finish.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _transcribing = false;
          _stopTranscription = null;
        });
      }
    }
    if (mounted &&
        transcribed &&
        !_transcriptionCancelled &&
        widget.autoProcessVoice) {
      await _reviewText(useAi: widget.onAiReview != null);
    }
  }

  void _cancelTranscription() {
    setState(() => _transcriptionCancelled = true);
    _stopTranscription?.call();
  }

  @override
  Widget build(BuildContext context) {
    final review = _review;
    final mobile = MediaQuery.sizeOf(context).width < 720;
    final drafts = widget.drafts.reversed.where((entry) => !entry.applied);
    final selectedDraft = _selectedDraft;
    final hasText = _controller.text.trim().isNotEmpty;
    final useAiByDefault = widget.useAiByDefault && widget.onAiReview != null;
    final canReview = !_working && (hasText || !useAiByDefault);
    final canApply = !_working && _selected.isNotEmpty;
    final reviewLabel = useAiByDefault ? 'Review with AI' : 'Review';
    final showLists =
        review == null && _controller.text.isEmpty && selectedDraft == null;
    final savedCaptures = widget.showSavedCaptures && showLists
        ? widget.drafts.reversed.where((entry) => entry.applied)
        : const Iterable<CaptureArchiveEntry>.empty();
    return PopScope(
      canPop: !_working,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: mobile ? MediaQuery.viewInsetsOf(context).bottom : 0,
        ),
        child: SafeArea(
          top: false,
          bottom: mobile,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.showSavedCaptures
                              ? 'Capture inbox'
                              : 'Capture review',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (widget.offerVoice && selectedDraft == null)
                        IconButton(
                          tooltip: 'Record voice',
                          onPressed: _working
                              ? null
                              : () => Navigator.pop(
                                  context,
                                  CaptureReviewVoiceRequest(
                                    _controller.text.trim(),
                                  ),
                                ),
                          icon: const Icon(Icons.mic_none_rounded),
                        ),
                      IconButton(
                        tooltip: widget.showSavedCaptures
                            ? 'Close capture inbox'
                            : 'Close capture review',
                        onPressed: _working
                            ? null
                            : () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (selectedDraft?.audio != null)
                    Wrap(
                      spacing: 8,
                      children: [
                        if (widget.onPlayDraft != null)
                          TextButton.icon(
                            onPressed: _working
                                ? null
                                : () => widget.onPlayDraft!(selectedDraft!),
                            icon: const Icon(
                              Icons.play_circle_outline_rounded,
                              size: 18,
                            ),
                            label: const Text('Play recording'),
                          ),
                        if (_transcribing)
                          TextButton(
                            onPressed:
                                _transcriptionCancelled ||
                                    _stopTranscription == null
                                ? null
                                : _cancelTranscription,
                            child: Text(
                              _transcriptionCancelled
                                  ? 'Stopping…'
                                  : 'Stop transcription',
                            ),
                          )
                        else if (!hasText) ...[
                          if (_transcribeLocally != null)
                            TextButton(
                              onPressed: _working ? null : _transcribe,
                              child: const Text('Transcribe locally'),
                            )
                          else if (widget.onSetupLocalTranscription != null)
                            TextButton(
                              onPressed: _working
                                  ? null
                                  : _setupLocalTranscription,
                              child: const Text('Set up local transcription'),
                            ),
                          if (widget.onCloudTranscribe != null)
                            TextButton(
                              onPressed: _working
                                  ? null
                                  : () => _transcribe(cloud: true),
                              child: const Text('Transcribe with API'),
                            ),
                        ],
                      ],
                    ),
                  TextField(
                    controller: _controller,
                    autofillHints: null,
                    enabled: !_working,
                    minLines: 2,
                    maxLines: 6,
                    maxLength: 12000,
                    onChanged: (_) => _clearReview(),
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: selectedDraft?.audio == null
                          ? 'Capture text'
                          : 'Transcript',
                      hintText: selectedDraft?.audio == null
                          ? 'Add a task, event, or note'
                          : 'Type what you said',
                      counterText: '',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  if (showLists && drafts.isNotEmpty)
                    ExpansionTile(
                      title: const Text('Saved drafts'),
                      tilePadding: EdgeInsets.zero,
                      children: [
                        for (final draft in drafts.take(_draftLimit))
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              draft.text.isEmpty ? 'Voice capture' : draft.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: !_working
                                ? () => setState(() {
                                    _selectedDraft = draft;
                                    _controller.text = draft.text;
                                    _error = null;
                                  })
                                : null,
                          ),
                        if (drafts.skip(_draftLimit).isNotEmpty)
                          TextButton(
                            onPressed: () => setState(() => _draftLimit += 10),
                            child: const Text('Show more drafts'),
                          ),
                      ],
                    ),
                  if (savedCaptures.isNotEmpty)
                    ExpansionTile(
                      title: const Text('Saved captures'),
                      tilePadding: EdgeInsets.zero,
                      children: [
                        for (final entry in savedCaptures.take(_savedLimit))
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              entry.text.isEmpty ? 'Voice capture' : entry.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: _SavedCaptureTime(entry.capturedAt),
                            onTap: () => _showSavedCapture(entry),
                          ),
                        if (savedCaptures.skip(_savedLimit).isNotEmpty)
                          TextButton(
                            onPressed: () => setState(() => _savedLimit += 10),
                            child: const Text('Show more captures'),
                          ),
                      ],
                    ),
                  if (review != null) ...[
                    const SizedBox(height: 14),
                    for (final proposal in review.proposals)
                      _ProposalTile(
                        proposal: proposal,
                        anchor: review.input.context.anchor,
                        defaultTaskDate: widget.defaultTaskDate,
                        defaultCategory: widget.defaultCategory,
                        featureDisabled: widget.disabledKinds.contains(
                          proposal.draft.kind,
                        ),
                        workout: _workouts[proposal],
                        workoutComplete: _completedWorkouts.contains(proposal),
                        toggleWorkoutComplete:
                            _working || !_selected.contains(proposal)
                            ? null
                            : (checked) => setState(() {
                                if (checked == true) {
                                  _completedWorkouts.add(proposal);
                                } else {
                                  _completedWorkouts.remove(proposal);
                                }
                              }),
                        selected: _selected.contains(proposal),
                        toggle:
                            _working ||
                                !proposal.isReady ||
                                widget.disabledKinds.contains(
                                  proposal.draft.kind,
                                )
                            ? null
                            : (value) => setState(() {
                                if (value == true) {
                                  _selected.add(proposal);
                                } else {
                                  _selected.remove(proposal);
                                  _completedWorkouts.remove(proposal);
                                }
                              }),
                      ),
                    for (final issue in review.issues)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Text(
                          issue.message,
                          style: const TextStyle(color: muted),
                        ),
                      ),
                  ],
                  if (_error case final error?) ...[
                    const SizedBox(height: 9),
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
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (_usingAi && widget.onCancelAi != null)
                          TextButton(
                            onPressed: widget.onCancelAi,
                            child: const Text('Cancel AI'),
                          )
                        else if (!_working &&
                            hasText &&
                            useAiByDefault &&
                            review == null)
                          TextButton(
                            onPressed: _reviewText,
                            child: const Text('Review on device'),
                          )
                        else if (!_working &&
                            hasText &&
                            !useAiByDefault &&
                            widget.onAiReview != null)
                          OutlinedButton(
                            onPressed: () => _reviewText(useAi: true),
                            child: const Text('Review with AI'),
                          ),
                        FilledButton(
                          key: ValueKey(
                            review == null ? 'review-capture' : 'apply-capture',
                          ),
                          onPressed: review == null
                              ? (canReview
                                    ? () => _reviewText(useAi: useAiByDefault)
                                    : null)
                              : (canApply ? _addSelected : null),
                          child: Text(
                            _usingAi
                                ? 'Reviewing…'
                                : _transcribing
                                ? 'Transcribing…'
                                : _working
                                ? 'Saving…'
                                : review == null
                                ? reviewLabel
                                : _selected.length == 1
                                ? 'Add 1 item'
                                : 'Add ${_selected.length} items',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SavedCaptureTime extends StatelessWidget {
  const _SavedCaptureTime(this.capturedAt);

  final DateTime capturedAt;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final local = capturedAt.toLocal();
    final date = localizations.formatShortDate(local);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return Text('$date · $time', maxLines: 1, overflow: TextOverflow.ellipsis);
  }
}

class _ProposalTile extends StatelessWidget {
  const _ProposalTile({
    required this.proposal,
    required this.anchor,
    required this.selected,
    required this.toggle,
    required this.featureDisabled,
    required this.defaultTaskDate,
    required this.defaultCategory,
    required this.workout,
    required this.workoutComplete,
    required this.toggleWorkoutComplete,
  });

  final CaptureProposal proposal;
  final DateTime anchor;
  final bool selected;
  final ValueChanged<bool?>? toggle;
  final bool featureDisabled;
  final DateTime? Function(DateTime)? defaultTaskDate;
  final String? Function(CaptureProposal)? defaultCategory;
  final CaptureWorkoutPreview? workout;
  final bool workoutComplete;
  final ValueChanged<bool?>? toggleWorkoutComplete;

  @override
  Widget build(BuildContext context) {
    final draft = proposal.draft;
    final sessionNote = workout?.requiresNoteSelection == true ? workout : null;
    final localizations = MaterialLocalizations.of(context);
    String date(DateTime value) => localizations.formatMediumDate(value);
    String time(DateTime value) => localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(value),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    String calendarDetail(
      CaptureEventDraft event,
      DateTime start,
      DateTime end,
    ) {
      if (!event.usesRepeatOrTimeZone) {
        return event.allDay
            ? '${date(start)} · All day'
            : '${date(start)} · ${time(start)}–${time(end)}';
      }
      final zoneId = event.timeZoneId;
      final zone = zoneId == null ? null : calendarEntryZoneForId(zoneId);
      final first = zone?.wallAt(start) ?? start;
      final last = zone?.wallAt(end) ?? end;
      final includesNextDay = !DateUtils.isSameDay(first, last);
      return [
        if (event.repeatWeekday case final weekday?)
          'Every ${calendarWeekdayLabel(weekday)}',
        date(first),
        if (event.allDay)
          'All day'
        else
          '${time(first)}–${includesNextDay ? '${date(last)}, ' : ''}${time(last)}',
        ?zoneId,
      ].join(' · ');
    }

    final label = switch (draft.kind) {
      CaptureIntentKind.task => 'Task',
      CaptureIntentKind.event => 'Event',
      CaptureIntentKind.note => 'Note',
      CaptureIntentKind.workout => 'Workout entry',
      CaptureIntentKind.meal => 'Meal draft',
      CaptureIntentKind.completeTask => 'Complete task',
    };
    final category =
        draft.category ??
        (defaultCategory != null
            ? defaultCategory!(proposal)
            : switch (draft.kind) {
                CaptureIntentKind.task || CaptureIntentKind.event => 'personal',
                CaptureIntentKind.workout => 'gym',
                CaptureIntentKind.meal => 'health',
                _ => null,
              });
    final preferred = defaultTaskDate == null
        ? anchor
        : defaultTaskDate!(anchor);
    final detail = switch (draft) {
      CaptureTaskDraft(:final dueDate?, :final repeatWeekday?) =>
        'Every ${calendarWeekdayLabel(repeatWeekday)} · First ${date(dueDate)}',
      CaptureTaskDraft(:final dueAt?) =>
        'Due ${date(dueAt.toLocal())} at ${time(dueAt.toLocal())}',
      CaptureTaskDraft(:final dueDate) =>
        dueDate == null
            ? (preferred == null ? 'Inbox' : '${date(preferred)} (default)')
            : 'Due ${date(dueDate)}',
      CaptureEventDraft(:final start?, :final end?) => calendarDetail(
        draft,
        start,
        end,
      ),
      _ => null,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: selected,
          onChanged: toggle,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(
            sessionNote == null
                ? workout?.draft?.title ?? draft.title
                : 'Save as session note',
          ),
          subtitle: Text(
            sessionNote != null
                ? '${draft.title}\n${sessionNote.detail}'
                : [
                    label,
                    if (category != null)
                      WorkspaceCategoryPalette.labelFor(context, category),
                    if (featureDisabled) 'Feature turned off',
                    if (proposal.requiresSelection) 'AI suggestion',
                    if (draft is CaptureTaskDraft)
                      ?taskSchedulingHoldHint(draft.title)?.message,
                    ?detail,
                    ?workout?.detail,
                    if (proposal.missingRequired.isNotEmpty)
                      'Needs ${proposal.missingRequired.join(', ')}',
                    for (final issue in proposal.issues) issue.message,
                  ].join(' · '),
          ),
        ),
        if (selected && workout?.draft?.canConfirmCompletion == true)
          CheckboxListTile(
            dense: true,
            value: workoutComplete,
            onChanged: toggleWorkoutComplete,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              workout?.draft?.kind == GymWorkoutCaptureKind.strength
                  ? 'Mark these sets done'
                  : 'Mark this exercise done',
            ),
          ),
        const Divider(),
      ],
    );
  }
}
