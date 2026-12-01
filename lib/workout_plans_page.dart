import 'package:material_ui/material_ui.dart';

import 'gym_mode_ui.dart';
import 'gym_rest_timer.dart';
import 'ui_theme.dart';
import 'workout_metrics_ui.dart';
import 'workout_plan.dart';
import 'workout_plan_edit.dart';

class WorkoutPlansPage extends StatefulWidget {
  const WorkoutPlansPage({
    required this.plans,
    required this.onSave,
    this.initialPlan,
    this.onClose,
    super.key,
  });

  final List<WorkoutPlan> plans;
  final SaveWorkoutPlan onSave;
  final WorkoutPlan? initialPlan;

  /// Embeds the plan and exercise editors in the desktop workspace.
  final VoidCallback? onClose;

  @override
  WorkoutPlansPageState createState() => WorkoutPlansPageState();
}

typedef _ExerciseEdit = ({WorkoutExercise exercise, bool removed});
typedef _PlanWorkspace = ({
  List<WorkoutPlan> plans,
  VoidCallback onBack,
  ValueChanged<WorkoutPlan> onSelect,
});
typedef _ExerciseWorkspace = ({
  String planName,
  List<WorkoutExercise> exercises,
  VoidCallback onBack,
  ValueChanged<WorkoutExercise> onSelect,
});

class WorkoutPlansPageState extends State<WorkoutPlansPage> {
  late List<WorkoutPlan> _plans = widget.plans;
  ({WorkoutPlan? plan, GlobalKey<_WorkoutPlanEditorState> key})? _draft;
  final _planTrigger = FocusNode(debugLabel: 'Workout plan trigger');
  bool _hasPlanTrigger = false;
  String? _planTriggerId;

  /// Goes back one layer in the embedded desktop workspace.
  void requestBack() {
    if (_draft case (key: final key, plan: _)) {
      key.currentState?.requestBack();
    } else {
      widget.onClose?.call();
    }
  }

  /// Checks both active drafts before the workspace changes destinations.
  Future<bool> confirmLeaving() async {
    final editor = _draft?.key.currentState;
    if (editor?._saving == true) return false;
    if (editor == null || !editor._hasUnsavedChanges) return true;
    return _confirm(context, 'Discard changes?', 'Discard');
  }

  void _showList() {
    setState(() => _draft = null);
    _restoreTriggerFocus(_planTrigger);
  }

  void _openDraft(WorkoutPlan? plan) {
    setState(() {
      _draft = (plan: plan, key: GlobalKey());
      _hasPlanTrigger = true;
      _planTriggerId = plan?.id;
    });
  }

  @override
  void didUpdateWidget(covariant WorkoutPlansPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.plans != oldWidget.plans) _plans = widget.plans;
  }

  @override
  void dispose() {
    _planTrigger.dispose();
    super.dispose();
  }

  Future<WorkoutPlanSaveResult> _savePlan(WorkoutPlanEdit edit) async {
    final outcome = await widget.onSave(edit);
    if (outcome.plans case final plans? when mounted) {
      setState(() => _plans = plans);
    }
    return outcome;
  }

  Future<void> _edit([WorkoutPlan? plan]) async {
    if (widget.onClose != null) {
      _openDraft(plan);
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => MobileModeFrame(
          mode: 'gym',
          child: _WorkoutPlanEditor(
            plan: plan,
            onSave: _savePlan,
            onComplete: () => Navigator.pop(context),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.initialPlan case final plan?) {
      return _WorkoutPlanEditor(
        plan: plan,
        onSave: _savePlan,
        onComplete: () => Navigator.pop(context),
      );
    }

    if (_draft case (plan: final plan, key: final key)) {
      return _WorkoutPlanEditor(
        key: key,
        plan: plan,
        onSave: _savePlan,
        workspace: (plans: _plans, onBack: _showList, onSelect: _openDraft),
        onComplete: _showList,
      );
    }

    final onClose = widget.onClose;
    final hasPlanTrigger = onClose != null && _hasPlanTrigger;
    final showNewFocus =
        hasPlanTrigger && !_plans.any((plan) => plan.id == _planTriggerId);
    final page = _PlanPage(
      title: 'Workout plans',
      back: onClose == null ? null : ('Back to workout', requestBack),
      autofocusBack: !hasPlanTrigger,
      action: FilledButton(
        focusNode: showNewFocus ? _planTrigger : null,
        onPressed: _edit,
        child: const Text('New workout'),
      ),
      children: [
        if (_plans.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 7),
            child: Text(
              'No workout plans yet.',
              style: TextStyle(color: muted),
            ),
          ),
        if (_plans.isNotEmpty)
          _PlanCard(
            children: [
              for (final (index, plan) in _plans.indexed) ...[
                if (index > 0) const Divider(indent: 13, endIndent: 13),
                _PlanRow(
                  title: plan.name,
                  detail: _scheduleLabel(context, plan.schedule),
                  icon: Icons.fitness_center_outlined,
                  focusNode: hasPlanTrigger && plan.id == _planTriggerId
                      ? _planTrigger
                      : null,
                  onTap: () => _edit(plan),
                ),
              ],
            ],
          ),
      ],
    );
    return onClose == null
        ? page
        : PopScope<void>(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) requestBack();
            },
            child: page,
          );
  }
}

const _scheduleKinds = {
  WorkoutScheduleKind.once: 'Once',
  WorkoutScheduleKind.weekdays: 'Weekdays',
  WorkoutScheduleKind.interval: 'Every N days',
};

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

const _weekdayLabels = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const _exerciseKinds = {
  WorkoutExerciseKind.cardio: 'Cardio',
  WorkoutExerciseKind.strength: 'Strength',
};

String _scheduleLabel(BuildContext context, WorkoutSchedule schedule) {
  final date = MaterialLocalizations.of(context)
      .formatShortDate(schedule.startDate);
  return switch (schedule.kind) {
    WorkoutScheduleKind.once => date,
    WorkoutScheduleKind.weekdays =>
      '${schedule.weekdays.map((index) => _weekdays[index - 1]).join(', ')} · Starts $date',
    WorkoutScheduleKind.interval =>
      '${schedule.intervalDays == 1 ? 'Daily' : 'Every ${schedule.intervalDays} days'} · Starts $date',
  };
}

class _WorkoutPlanEditor extends StatefulWidget {
  const _WorkoutPlanEditor({
    required this.plan,
    required this.onSave,
    required this.onComplete,
    this.workspace,
    super.key,
  });

  final WorkoutPlan? plan;
  final SaveWorkoutPlan onSave;
  final VoidCallback onComplete;
  final _PlanWorkspace? workspace;

  @override
  State<_WorkoutPlanEditor> createState() => _WorkoutPlanEditorState();
}

class _WorkoutPlanEditorState extends State<_WorkoutPlanEditor> {
  final _form = GlobalKey<FormState>();
  final _saveStatus = GlobalKey();
  final _saveFocus = FocusNode(debugLabel: 'Save workout');
  final _nameFocus = FocusNode(debugLabel: 'Workout name');
  final _exerciseTrigger = FocusNode(debugLabel: 'Workout exercise trigger');
  late final _id = widget.plan?.id ?? newWorkoutId();
  late String _name = widget.plan?.name ?? '';
  late WorkoutScheduleKind _kind =
      widget.plan?.schedule.kind ?? WorkoutScheduleKind.once;
  late DateTime _start =
      widget.plan?.schedule.startDate ?? DateUtils.dateOnly(DateTime.now());
  late String _interval = (widget.plan?.schedule.intervalDays ?? 2).toString();
  late final Set<int> _selectedDays = {...?widget.plan?.schedule.weekdays};
  late final List<WorkoutExercise> _exercises = [...?widget.plan?.exercises];
  ({WorkoutExercise? exercise, GlobalKey<_WorkoutExerciseEditorState> key})?
  _exerciseDraft;
  bool _hasExerciseTrigger = false;
  String? _exerciseTriggerId;
  bool _dirty = false;
  bool _noWeekdays = false;
  bool _saving = false;
  WorkoutPlanEdit? _lastSave;
  WorkoutPlanSaveResult? _saveOutcome;

  bool get _hasUnsavedChanges =>
      _dirty || (_exerciseDraft?.key.currentState?._dirty ?? false);
  bool get _focusNameOnEntry => widget.workspace != null && widget.plan == null;

  void requestBack() {
    if (_saving) return;
    if (_exerciseDraft case (key: final key, exercise: _)) {
      key.currentState?.requestBack();
    } else {
      _leavePlan(widget.workspace?.onBack ?? () => Navigator.pop(context));
    }
  }

  @override
  void initState() {
    super.initState();
    if (_focusNameOnEntry) _nameFocus.requestFocus();
  }

  @override
  void dispose() {
    _nameFocus.dispose();
    _saveFocus.dispose();
    _exerciseTrigger.dispose();
    super.dispose();
  }

  void _markDirty() {
    if (!_dirty || _lastSave?.removed == true) setState(_updateDraft);
  }

  void _updateDraft() {
    _dirty = true;
    if (_lastSave?.removed == true) {
      _lastSave = null;
      _saveOutcome = null;
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime(_start.year < 1900 ? _start.year : 1900),
      lastDate: DateTime(_start.year > 2200 ? _start.year : 2200, 12, 31),
      helpText: _kind == WorkoutScheduleKind.once
          ? 'Choose workout date'
          : 'Choose start date',
    );
    if (!mounted || picked == null || DateUtils.isSameDay(picked, _start)) {
      return;
    }
    setState(() {
      _start = picked;
      _updateDraft();
    });
  }

  Future<void> _editExercise([WorkoutExercise? exercise]) async {
    if (widget.workspace != null) {
      _openExercise(exercise);
      return;
    }
    final edit = await Navigator.of(context).push<_ExerciseEdit>(
      MaterialPageRoute(
        builder: (context) => MobileModeFrame(
          mode: 'gym',
          child: _WorkoutExerciseEditor(
            exercise: exercise,
            onComplete: (edit) => Navigator.pop(context, edit),
          ),
        ),
      ),
    );
    if (mounted && edit != null) _applyExercise(edit);
  }

  void _openExercise(WorkoutExercise? exercise) {
    setState(() {
      _exerciseDraft = (exercise: exercise, key: GlobalKey());
      _hasExerciseTrigger = true;
      _exerciseTriggerId = exercise?.id;
    });
  }

  void _showPlan() {
    setState(() => _exerciseDraft = null);
    _restoreTriggerFocus(_exerciseTrigger);
  }

  void _applyExercise(_ExerciseEdit edit) {
    final index = _exercises.indexWhere((item) => item.id == edit.exercise.id);
    final embedded = _exerciseDraft != null;
    setState(() {
      _exerciseDraft = null;
      _updateDraft();
      if (edit.removed) {
        if (index >= 0) _exercises.removeAt(index);
      } else if (index < 0) {
        _exercises.add(edit.exercise);
      } else {
        _exercises[index] = edit.exercise;
      }
    });
    if (embedded) _restoreTriggerFocus(_exerciseTrigger);
  }

  Future<void> _leavePlan(VoidCallback leave) async {
    if (_saving) return;
    if (!_dirty || await _confirm(context, 'Discard changes?', 'Discard')) {
      if (mounted) leave();
    }
  }

  WorkoutPlan? _validatedPlan() {
    final noWeekdays =
        _kind == WorkoutScheduleKind.weekdays && _selectedDays.isEmpty;
    setState(() => _noWeekdays = noWeekdays);
    if (!_validateForm(_form) || noWeekdays) return null;

    return WorkoutPlan(
      id: _id,
      name: _name.trim(),
      schedule: WorkoutSchedule(
        kind: _kind,
        startDate: _start,
        weekdays: _kind == WorkoutScheduleKind.weekdays
            ? (_selectedDays.toList()..sort())
            : const [],
        intervalDays: _kind == WorkoutScheduleKind.interval
            ? int.parse(_interval.trim())
            : 1,
      ),
      exercises: List.unmodifiable(_exercises),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final previous = _lastSave;
    if (previous?.removed == true) {
      await _submit(previous!);
      return;
    }
    final plan = _validatedPlan();
    if (plan == null) return;
    await _submit((
      original: previous == null ? widget.plan : previous.original,
      plan: previous == null ? plan : plan.copyWith(id: previous.plan.id),
      removed: false,
    ));
  }

  Future<void> _submit(WorkoutPlanEdit edit) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _lastSave = edit;
      _saveOutcome = null;
    });
    WorkoutPlanSaveResult outcome;
    try {
      outcome = await widget.onSave(edit);
    } on Object {
      outcome = const WorkoutPlanSaveResult.failed(
        'The workout could not be saved. Your edits are still here.',
      );
    }
    if (!mounted) return;
    if (outcome.message == null) {
      widget.onComplete();
      return;
    }
    setState(() {
      _saving = false;
      _saveOutcome = outcome;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_saveStatus.currentContext case final status?) {
        Scrollable.ensureVisible(status);
      }
      if (_saveFocus.context?.mounted == true) _saveFocus.requestFocus();
    });
  }

  Future<void> _delete() async {
    if (_saving) return;
    final confirmed = await _confirm(context, 'Delete workout plan?', 'Delete');
    if (!mounted || !confirmed) return;
    final original = widget.plan!;
    await _submit((original: original, plan: original, removed: true));
  }

  Future<void> _reviewConflict() async {
    final conflict = _saveOutcome!.conflict!;
    final edit = _lastSave!;
    final draft = edit.removed ? edit.plan : _validatedPlan();
    if (draft == null) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => _WorkoutConflictDialog(
        saved: conflict.savedPlan,
        draft: draft,
        removing: edit.removed,
      ),
    );
    if (!mounted) return;
    if (accepted != true) {
      if (edit.removed) {
        setState(() {
          _lastSave = null;
          _saveOutcome = null;
        });
      }
      return;
    }
    if (edit.removed) {
      widget.onComplete();
    } else {
      await _submit((
        original: null,
        plan: draft.copyWith(id: newWorkoutId()),
        removed: false,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final workspace = widget.workspace;
    if (_exerciseDraft case (exercise: final exercise, key: final key)) {
      return _WorkoutExerciseEditor(
        key: key,
        exercise: exercise,
        onComplete: _applyExercise,
        workspace: (
          planName: _name.trim().isEmpty ? 'New workout' : _name.trim(),
          exercises: _exercises,
          onBack: _showPlan,
          onSelect: _openExercise,
        ),
      );
    }

    final date = MaterialLocalizations.of(context).formatShortDate(_start);
    final hasExerciseTrigger = workspace != null && _hasExerciseTrigger;
    final showAddFocus =
        hasExerciseTrigger &&
        !_exercises.any((exercise) => exercise.id == _exerciseTriggerId);
    final review = _saveOutcome?.conflict != null;
    final message = _saveOutcome?.message;
    return PopScope<void>(
      canPop: workspace == null && !_dirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) requestBack();
      },
      child: _PlanPage(
        title: plan == null ? 'New workout' : 'Edit workout',
        back: workspace == null ? null : ('Back to workout plans', requestBack),
        autofocusBack: !hasExerciseTrigger && !_focusNameOnEntry,
        saving: _saving,
        sidebar: workspace == null || workspace.plans.isEmpty
            ? null
            : _PlanContextPanel(
                title: 'Workout plans',
                itemCount: workspace.plans.length,
                itemBuilder: (context, index) {
                  final item = workspace.plans[index];
                  return _PlanContextRow(
                    title: item.name,
                    detail: _scheduleLabel(context, item.schedule),
                    selected: item.id == plan?.id,
                    onTap: () => _leavePlan(() => workspace.onSelect(item)),
                  );
                },
              ),
        action: FilledButton(
          focusNode: _saveFocus,
          onPressed: _saving
              ? null
              : review
              ? _reviewConflict
              : _save,
          child: Text(
            _saving
                ? 'Saving workout…'
                : review
                ? 'Review saved workout'
                : message == null
                ? 'Save workout'
                : _lastSave?.removed == true
                ? 'Retry deletion'
                : 'Retry save',
          ),
        ),
        form: _form,
        children: [
          if (message != null)
            Padding(
              key: _saveStatus,
              padding: const EdgeInsets.only(bottom: 12),
              child: Semantics(
                container: true,
                liveRegion: true,
                child: Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
          TextFormField(
            focusNode: _nameFocus,
            initialValue: _name,
            decoration: _field('Workout name'),
            textCapitalization: TextCapitalization.sentences,
            validator: _requiredName,
            onChanged: (name) {
              _name = name;
              _markDirty();
            },
          ),
          const SizedBox(height: 23),
          const _Heading('Schedule'),
          _PlanCard(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 5),
                child: _Choices(
                  options: _scheduleKinds,
                  selected: _kind,
                  onSelected: (kind) {
                    if (_kind == kind) return;
                    setState(() {
                      _kind = kind;
                      if (kind == WorkoutScheduleKind.weekdays &&
                          _selectedDays.isEmpty) {
                        _selectedDays.add(_start.weekday);
                      }
                      _noWeekdays = false;
                      _updateDraft();
                    });
                  },
                ),
              ),
              const Divider(indent: 12, endIndent: 12),
              _PlanRow(
                title: _kind == WorkoutScheduleKind.once
                    ? 'Date'
                    : 'Start date',
                detail: date,
                icon: Icons.calendar_today_outlined,
                onTap: _pickDate,
              ),
              if (_kind == WorkoutScheduleKind.weekdays)
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _WeekdayChoices(
                        selectedDays: _selectedDays,
                        onChanged: (day, selected) => setState(() {
                          if (selected) {
                            _selectedDays.add(day);
                          } else {
                            _selectedDays.remove(day);
                          }
                          _noWeekdays = false;
                          _updateDraft();
                        }),
                      ),
                      if (_noWeekdays)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'Choose one or more weekdays.',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (_kind == WorkoutScheduleKind.interval)
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 13),
                  child: _NumberField(
                    label: 'Repeat every (days)',
                    value: _interval,
                    integer: true,
                    minimum: 1,
                    isRequired: true,
                    onChanged: (interval) {
                      _interval = interval;
                      _markDirty();
                    },
                  ),
                ),
            ],
          ),
          const SizedBox(height: 25),
          const _Heading('Exercises'),
          if (_exercises.isNotEmpty)
            _PlanCard(
              children: [
                for (final (index, exercise) in _exercises.indexed) ...[
                  if (index > 0) const Divider(indent: 13, endIndent: 13),
                  _PlanRow(
                    title: exercise.name,
                    detail: _exerciseLabel(exercise),
                    focusNode:
                        hasExerciseTrigger && exercise.id == _exerciseTriggerId
                        ? _exerciseTrigger
                        : null,
                    onTap: () => _editExercise(exercise),
                  ),
                ],
              ],
            ),
          const SizedBox(height: 5),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              focusNode: showAddFocus ? _exerciseTrigger : null,
              onPressed: _editExercise,
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text('Add exercise'),
            ),
          ),
          if (plan != null) ...[
            const SizedBox(height: 18),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: _delete,
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                child: const Text('Delete workout plan'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _exerciseLabel(WorkoutExercise exercise) => switch (exercise.kind) {
  WorkoutExerciseKind.cardio =>
    '${_decimalText(exercise.distanceKm)} km · ${_decimalText(exercise.inclinePercent)}% incline · ${exercise.minutes} min',
  WorkoutExerciseKind.strength =>
    '${exercise.sets.length} ${exercise.sets.length == 1 ? 'set' : 'sets'}',
};

class _WorkoutExerciseEditor extends StatefulWidget {
  const _WorkoutExerciseEditor({
    required this.exercise,
    required this.onComplete,
    this.workspace,
    super.key,
  });

  final WorkoutExercise? exercise;
  final ValueChanged<_ExerciseEdit> onComplete;
  final _ExerciseWorkspace? workspace;

  @override
  State<_WorkoutExerciseEditor> createState() => _WorkoutExerciseEditorState();
}

class _WorkoutExerciseEditorState extends State<_WorkoutExerciseEditor> {
  final _form = GlobalKey<FormState>();
  final _nameFocus = FocusNode(debugLabel: 'Exercise name');
  late final _id = widget.exercise?.id ?? newWorkoutId();
  late String _name = widget.exercise?.name ?? '';
  late WorkoutExerciseKind _kind =
      widget.exercise?.kind ?? WorkoutExerciseKind.strength;
  late String _km = _decimalText(widget.exercise?.distanceKm ?? 0);
  late String _incline = _decimalText(widget.exercise?.inclinePercent ?? 0);
  late String _minutes = (widget.exercise?.minutes ?? 0).toString();
  late Duration _restAfter = Duration(
    seconds: widget.exercise?.restAfterSeconds ?? 0,
  );
  late List<WorkoutMetric> _metrics = [...?widget.exercise?.metrics];
  late final List<_SetDraft> _sets = [
    for (final set in widget.exercise?.sets ?? const <WorkoutSet>[])
      _SetDraft(set),
  ];
  bool _dirty = false;
  WorkoutWeightUnit _weightUnit = WorkoutWeightUnit.kilograms;
  bool _selectedWeightUnit = false;

  bool get _focusNameOnEntry =>
      widget.workspace != null && widget.exercise == null;

  @override
  void initState() {
    super.initState();
    if (_focusNameOnEntry) _nameFocus.requestFocus();
    if (widget.exercise == null && _kind == WorkoutExerciseKind.strength) {
      _sets.add(_SetDraft(WorkoutSet(id: newWorkoutId())));
    }
    _loadWeightUnit();
  }

  @override
  void dispose() {
    _nameFocus.dispose();
    super.dispose();
  }

  Future<void> _loadWeightUnit() async {
    final unit = await readWorkoutWeightUnit();
    if (!mounted ||
        _selectedWeightUnit ||
        _sets.any((set) => set.weightInput != null)) {
      return;
    }
    setState(() => _weightUnit = unit);
  }

  void _changeWeightUnit(WorkoutWeightUnit unit) {
    if (unit == _weightUnit) return;
    if (_sets.any((set) => !set.validWeight)) {
      _validateForm(_form);
      return;
    }
    setState(() {
      for (final set in _sets) {
        set.storeWeight(_weightUnit);
      }
      _selectedWeightUnit = true;
      _weightUnit = unit;
    });
    rememberWorkoutWeightUnit(unit);
  }

  Future<void> _editMetric({_SetDraft? set, WorkoutMetric? metric}) async {
    final edit = await showWorkoutMetricEditor(context, metric: metric);
    if (!mounted || edit == null || (set != null && !_sets.contains(set))) {
      return;
    }
    setState(() {
      if (set == null) {
        _metrics = applyWorkoutMetricEdit(_metrics, edit);
      } else {
        set.metrics = applyWorkoutMetricEdit(set.metrics, edit);
      }
      _dirty = true;
    });
  }

  Future<void> _editRest() async {
    final rest = await chooseWorkoutRestPreset(context, current: _restAfter);
    if (!mounted || rest == null || rest == _restAfter) return;
    setState(() {
      _restAfter = rest;
      _dirty = true;
    });
  }

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  Future<void> _leaveExercise(VoidCallback leave) async {
    if (!_dirty || await _confirm(context, 'Discard changes?', 'Discard')) {
      if (mounted) leave();
    }
  }

  void requestBack() =>
      _leaveExercise(widget.workspace?.onBack ?? () => Navigator.pop(context));

  void _save() {
    if (!_validateForm(_form)) return;
    final cardio = _kind == WorkoutExerciseKind.cardio;
    final exercise = WorkoutExercise(
      id: _id,
      name: _name.trim(),
      kind: _kind,
      distanceKm: cardio ? _parseDecimal(_km) ?? 0 : 0,
      inclinePercent: cardio ? _parseDecimal(_incline) ?? 0 : 0,
      minutes: cardio ? int.tryParse(_minutes.trim()) ?? 0 : 0,
      restAfterSeconds: _restAfter.inSeconds,
      sets: cardio
          ? const []
          : [for (final draft in _sets) draft.toSet(_weightUnit)],
      metrics: _metrics,
    );
    widget.onComplete((exercise: exercise, removed: false));
  }

  @override
  Widget build(BuildContext context) {
    final exercise = widget.exercise;
    final workspace = widget.workspace;
    return PopScope<_ExerciseEdit>(
      canPop: workspace == null && !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) requestBack();
      },
      child: _PlanPage(
        title: exercise == null ? 'Add exercise' : 'Edit exercise',
        back: workspace == null
            ? null
            : ('Back to workout editor', requestBack),
        autofocusBack: !_focusNameOnEntry,
        sidebar: workspace == null
            ? null
            : _PlanContextPanel(
                title: workspace.planName,
                description: 'Exercises',
                itemCount: workspace.exercises.length,
                itemBuilder: (context, index) {
                  final item = workspace.exercises[index];
                  return _PlanContextRow(
                    title: item.name,
                    detail: _exerciseLabel(item),
                    selected: item.id == exercise?.id,
                    onTap: () => _leaveExercise(() => workspace.onSelect(item)),
                  );
                },
              ),
        action: FilledButton(
          onPressed: _save,
          child: const Text('Save exercise'),
        ),
        form: _form,
        children: [
          TextFormField(
            focusNode: _nameFocus,
            initialValue: _name,
            decoration: _field('Exercise name'),
            textCapitalization: TextCapitalization.sentences,
            validator: _requiredName,
            onChanged: (name) {
              _name = name;
              _markDirty();
            },
          ),
          const SizedBox(height: 22),
          const _Heading('Type'),
          _Choices(
            options: _exerciseKinds,
            selected: _kind,
            onSelected: (kind) {
              if (kind == _kind) return;
              setState(() {
                _kind = kind;
                _dirty = true;
                if (kind == WorkoutExerciseKind.strength && _sets.isEmpty) {
                  _sets.add(_SetDraft(WorkoutSet(id: newWorkoutId())));
                }
              });
            },
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _editRest,
              icon: const Icon(Icons.timer_outlined, size: 18),
              label: Text(
                'Rest after logging · ${workoutRestLabel(_restAfter)}',
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_kind == WorkoutExerciseKind.cardio)
            Column(
              spacing: 9,
              children: [
                _NumberField(
                  label: 'Distance (km)',
                  value: _km,
                  onChanged: (value) {
                    _km = value;
                    _markDirty();
                  },
                ),
                _NumberField(
                  label: 'Incline (%)',
                  value: _incline,
                  minimum: null,
                  onChanged: (value) {
                    _incline = value;
                    _markDirty();
                  },
                ),
                _NumberField(
                  label: 'Minutes',
                  value: _minutes,
                  integer: true,
                  onChanged: (value) {
                    _minutes = value;
                    _markDirty();
                  },
                ),
              ],
            )
          else ...[
            Row(
              children: [
                const Expanded(child: _Heading('Sets')),
                WorkoutWeightUnitMenu(
                  unit: _weightUnit,
                  onSelected: _changeWeightUnit,
                ),
              ],
            ),
            for (final (index, draft) in _sets.indexed) ...[
              _StrengthSetFields(
                key: ValueKey(draft.id),
                index: index,
                draft: draft,
                weightUnit: _weightUnit,
                onChange: _markDirty,
                onEditMetric: (metric) =>
                    _editMetric(set: draft, metric: metric),
                onRemove: () => setState(() {
                  _sets.removeAt(index);
                  _dirty = true;
                }),
              ),
              const SizedBox(height: 10),
            ],
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => setState(() {
                  _sets.add(_SetDraft(WorkoutSet(id: newWorkoutId())));
                  _dirty = true;
                }),
                icon: const Icon(Icons.add_rounded, size: 20),
                label: const Text('Add set'),
              ),
            ),
          ],
          _WorkoutMetricControls(
            metrics: _metrics,
            addLabel: 'Add exercise metric',
            onEdit: (metric) => _editMetric(metric: metric),
          ),
          if (exercise != null) ...[
            const SizedBox(height: 18),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () =>
                    widget.onComplete((exercise: exercise, removed: true)),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                child: const Text('Remove exercise'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SetDraft {
  _SetDraft(WorkoutSet set)
    : id = set.id,
      _weightKg = set.weightKg,
      reps = set.reps.toString(),
      metrics = set.metrics;

  final String id;
  double _weightKg;
  String? weightInput;
  String reps;
  List<WorkoutMetric> metrics;

  String weightText(WorkoutWeightUnit unit) =>
      weightInput ?? workoutWeightText(_weightKg, unit);

  bool get validWeight {
    if (weightInput == null || weightInput!.trim().isEmpty) return true;
    final amount = _parseDecimal(weightInput!);
    return amount != null && amount.isFinite && amount >= 0;
  }

  double _kilograms(WorkoutWeightUnit unit) => weightInput == null
      ? _weightKg
      : unit.toKilograms(_parseDecimal(weightInput!) ?? 0);

  void storeWeight(WorkoutWeightUnit unit) {
    _weightKg = _kilograms(unit);
    weightInput = null;
  }

  WorkoutSet toSet(WorkoutWeightUnit unit) => WorkoutSet(
    id: id,
    weightKg: _kilograms(unit),
    reps: int.parse(reps.trim()),
    metrics: metrics,
  );
}

class _StrengthSetFields extends StatelessWidget {
  const _StrengthSetFields({
    required this.index,
    required this.draft,
    required this.weightUnit,
    required this.onChange,
    required this.onEditMetric,
    required this.onRemove,
    super.key,
  });

  final int index;
  final _SetDraft draft;
  final WorkoutWeightUnit weightUnit;
  final VoidCallback onChange;
  final ValueChanged<WorkoutMetric?> onEditMetric;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final number = index + 1;
    final weight = _NumberField(
      key: ValueKey(weightUnit),
      label: 'Weight (${weightUnit.symbol})',
      value: draft.weightText(weightUnit),
      onChanged: (value) {
        draft.weightInput = value;
        onChange();
      },
    );
    final reps = _NumberField(
      label: 'Reps',
      value: draft.reps,
      integer: true,
      isRequired: true,
      onChanged: (value) {
        draft.reps = value;
        onChange();
      },
    );
    return _PlanCard(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(13, 1, 3, 0),
          child: Row(
            children: [
              Expanded(child: Text('Set $number', style: contentTitleStyle)),
              IconButton(
                tooltip: 'Remove set $number',
                icon: const Icon(Icons.close_rounded, size: 18, color: muted),
                onPressed: onRemove,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 3, 12, 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final stack =
                  constraints.maxWidth < 210 ||
                  MediaQuery.textScalerOf(context).scale(14) > 19;
              if (stack) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [weight, reps],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: weight),
                  const SizedBox(width: 9),
                  Expanded(child: reps),
                ],
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 6),
          child: _WorkoutMetricControls(
            metrics: draft.metrics,
            addLabel: 'Add set metric',
            onEdit: onEditMetric,
          ),
        ),
      ],
    );
  }
}

class _WorkoutMetricControls extends StatelessWidget {
  const _WorkoutMetricControls({
    required this.metrics,
    required this.addLabel,
    required this.onEdit,
  });

  final List<WorkoutMetric> metrics;
  final String addLabel;
  final ValueChanged<WorkoutMetric?> onEdit;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final metric in metrics)
          ActionChip(
            tooltip: 'Edit ${metric.label}',
            label: Text(
              '${metric.label} · ${workoutMetricValueText(metric)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: () => onEdit(metric),
          ),
        if (metrics.length < WorkoutMetric.maxPerItem)
          TextButton.icon(
            onPressed: () => onEdit(null),
            icon: const Icon(Icons.add_rounded, size: 17),
            label: Text(addLabel),
          ),
      ],
    ),
  );
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.label,
    required this.value,
    required this.onChanged,
    this.integer = false,
    this.minimum = 0,
    this.isRequired = false,
    super.key,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final bool integer;
  final int? minimum;
  final bool isRequired;

  String? _validate(String? source) {
    final text = source?.trim() ?? '';
    if (text.isEmpty) return isRequired ? 'Enter a value.' : null;
    final number = integer ? int.tryParse(text) : _parseDecimal(text);
    if (number == null || !number.isFinite) {
      return integer ? 'Use a whole number.' : 'Enter a number.';
    }
    if (minimum case final minimum? when number < minimum) {
      return 'Use $minimum or more.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => TextFormField(
    initialValue: value,
    decoration: _field(label),
    keyboardType: TextInputType.numberWithOptions(
      signed: minimum == null,
      decimal: !integer,
    ),
    textInputAction: TextInputAction.next,
    onChanged: onChanged,
    validator: _validate,
  );
}

String _decimalText(double number) =>
    number.toString().replaceFirst(RegExp(r'\.0$'), '');

double? _parseDecimal(String text) =>
    double.tryParse(text.trim().replaceAll(',', '.'));

String? _requiredName(String? value) =>
    (value?.trim().isEmpty ?? true) ? 'Enter a name.' : null;

bool _validateForm(GlobalKey<FormState> form) {
  final firstError = form.currentState!.validateGranularly().firstOrNull;
  if (firstError == null) return true;
  Scrollable.ensureVisible(firstError.context);
  return false;
}

InputDecoration _field(String label) {
  const radius = BorderRadius.all(Radius.circular(10));
  return InputDecoration(
    labelText: label,
    labelStyle: const TextStyle(color: muted),
    floatingLabelBehavior: FloatingLabelBehavior.always,
    filled: true,
    fillColor: raisedPaper,
    contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 14),
    border: OutlineInputBorder(borderRadius: radius),
    enabledBorder: OutlineInputBorder(
      borderRadius: radius,
      borderSide: const BorderSide(color: line),
    ),
    focusedBorder: const OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: accent, width: 1.5),
    ),
  );
}

Future<bool> _confirm(BuildContext context, String title, String action) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
}

void _restoreTriggerFocus(FocusNode trigger) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (trigger.context?.mounted != true || !trigger.canRequestFocus) return;
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
      trigger,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  });
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: raisedPaper,
    surfaceTintColor: Colors.transparent,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: contentSurfaceRadius,
      side: BorderSide(color: line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

class _PlanRow extends StatelessWidget {
  const _PlanRow({
    required this.title,
    required this.detail,
    required this.onTap,
    this.icon,
    this.focusNode,
  });

  final String title;
  final String detail;
  final VoidCallback onTap;
  final IconData? icon;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsetsDirectional.fromSTEB(13, 3, 10, 3),
    horizontalTitleGap: 11,
    leading: icon == null
        ? null
        : Container(
            width: 34,
            height: 34,
            decoration: const BoxDecoration(
              color: softAccent,
              borderRadius: BorderRadius.all(Radius.circular(9)),
            ),
            child: Icon(icon, color: accent, size: 17),
          ),
    title: Text(title, style: contentTitleStyle),
    subtitle: Text(detail, style: contentMetadataStyle),
    trailing: const Icon(Icons.chevron_right_rounded, color: muted, size: 18),
    focusNode: focusNode,
    onTap: onTap,
  );
}

class _WeekdayChoices extends StatelessWidget {
  const _WeekdayChoices({required this.selectedDays, required this.onChanged});

  final Set<int> selectedDays;
  final void Function(int day, bool selected) onChanged;

  @override
  Widget build(BuildContext context) {
    final chips = [
      for (final (index, label) in _weekdays.indexed)
        _dayChip(index + 1, label),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 286) return _row(chips);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 3,
          children: [
            _row(chips.take(4).toList()),
            _row(chips.skip(4).toList()),
          ],
        );
      },
    );
  }

  Widget _row(List<Widget> chips) =>
      Wrap(spacing: 4, runSpacing: 3, children: chips);

  Widget _dayChip(int day, String label) {
    final selected = selectedDays.contains(day);
    return FilterChip(
      label: Text(label, semanticsLabel: _weekdayLabels[day - 1]),
      labelStyle: contentMetadataStyle.copyWith(
        color: selected ? accent : ink,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
        fontSize: 12,
      ),
      selected: selected,
      selectedColor: softAccent,
      showCheckmark: false,
      shape: contentControlShape,
      side: BorderSide(color: selected ? accent.withValues(alpha: .28) : line),
      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.symmetric(horizontal: 3),
      onSelected: (selected) => onChanged(day, selected),
    );
  }
}

class _Choices<T> extends StatelessWidget {
  const _Choices({
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 7,
    runSpacing: 4,
    children: [
      for (final option in options.entries)
        ChoiceChip(
          label: Text(option.value),
          selected: option.key == selected,
          selectedColor: softAccent,
          shape: contentControlShape,
          side: BorderSide(
            color: option.key == selected
                ? accent.withValues(alpha: .28)
                : line,
          ),
          labelStyle: contentMetadataStyle.copyWith(
            color: option.key == selected ? accent : ink,
            fontWeight: FontWeight.w600,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          labelPadding: const EdgeInsets.symmetric(horizontal: 4),
          showCheckmark: false,
          onSelected: (_) => onSelected(option.key),
        ),
    ],
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Semantics(
      header: true,
      child: Text(label, style: sectionHeadingStyle),
    ),
  );
}

class _PlanContextPanel extends StatelessWidget {
  const _PlanContextPanel({
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
    this.description,
  });

  final String title;
  final String? description;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(17, 19, 17, 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: sectionHeadingStyle.copyWith(
                      color: colors.onSurface,
                      fontSize: 17,
                    ),
                  ),
                ),
                if (description case final label?)
                  Text(
                    label,
                    style: contentMetadataStyle.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              primary: false,
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
              itemCount: itemCount,
              itemBuilder: itemBuilder,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanContextRow extends StatelessWidget {
  const _PlanContextRow({
    required this.title,
    required this.detail,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: ListTile(
        shape: contentControlShape,
        selected: selected,
        selectedTileColor: colors.primaryContainer,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        title: Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: contentTitleStyle.copyWith(color: colors.onSurface),
        ),
        subtitle: Text(
          detail,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: contentMetadataStyle.copyWith(color: colors.onSurfaceVariant),
        ),
        onTap: selected ? null : onTap,
      ),
    );
  }
}

class _WorkoutConflictDialog extends StatelessWidget {
  const _WorkoutConflictDialog({
    required this.saved,
    required this.draft,
    required this.removing,
  });

  final WorkoutPlan? saved;
  final WorkoutPlan draft;
  final bool removing;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Review saved workout'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        if (saved case final workout?)
          _WorkoutConflictSummary(title: 'Saved workout', plan: workout)
        else
          const Text('The saved workout was removed in another window.'),
        _WorkoutConflictSummary(
          title: removing ? 'Workout you tried to delete' : 'Your draft',
          plan: draft,
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Keep editing'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: Text(removing ? 'Keep saved workout' : 'Save as new workout'),
      ),
    ],
  );
}

class _WorkoutConflictSummary extends StatelessWidget {
  const _WorkoutConflictSummary({required this.title, required this.plan});

  final String title;
  final WorkoutPlan plan;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      Semantics(
        container: true,
        header: true,
        child: Text(title, style: Theme.of(context).textTheme.titleSmall),
      ),
      Text(plan.name),
      Text(_scheduleLabel(context, plan.schedule)),
      for (final exercise in plan.exercises) ...[
        Text('${exercise.name} · ${_exerciseLabel(exercise)}'),
        for (final metric in exercise.metrics)
          Text('${metric.label} · ${workoutMetricValueText(metric)}'),
        for (final (index, set) in exercise.sets.indexed)
          Text(
            [
              'Set ${index + 1}',
              '${_decimalText(set.weightKg)} kg × ${set.reps}',
              for (final metric in set.metrics)
                '${metric.label} ${workoutMetricValueText(metric)}',
            ].join(' · '),
          ),
        if (exercise.restAfterSeconds > 0)
          Text('Rest · ${exercise.restAfterSeconds} sec'),
      ],
    ],
  );
}

class _PlanPage extends StatefulWidget {
  const _PlanPage({
    required this.title,
    required this.action,
    required this.children,
    this.form,
    this.back,
    this.sidebar,
    this.autofocusBack = true,
    this.saving = false,
  });

  final String title;
  final Widget action;
  final List<Widget> children;
  final GlobalKey<FormState>? form;
  final (String, VoidCallback)? back;
  final Widget? sidebar;
  final bool autofocusBack;
  final bool saving;

  @override
  State<_PlanPage> createState() => _PlanPageState();
}

enum _PlanActionLayout { footer, toolbar, scrolling }

class _PlanPageState extends State<_PlanPage> {
  final _backFocus = FocusNode(debugLabel: 'Back from workout editor');

  @override
  void initState() {
    super.initState();
    if (widget.back != null && widget.autofocusBack) {
      _restoreTriggerFocus(_backFocus);
    }
  }

  @override
  void dispose() {
    _backFocus.dispose();
    super.dispose();
  }

  Widget _body(
    double width, {
    _PlanActionLayout actions = _PlanActionLayout.footer,
  }) {
    final inset = width < 360 ? 16.0 : (width < 600 ? 20.0 : 36.0);
    final footer = actions == _PlanActionLayout.footer;
    final padding = EdgeInsets.fromLTRB(inset, footer ? 15 : 7, inset, 24);
    final scrolling = widget.form == null
        ? ListView(padding: padding, children: widget.children)
        : Form(
            key: widget.form,
            child: SingleChildScrollView(
              padding: padding,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...widget.children,
                  if (actions == _PlanActionLayout.scrolling)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: widget.action,
                    ),
                ],
              ),
            ),
          );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          children: [
            Expanded(
              child: ExcludeFocus(
                excluding: widget.saving,
                child: AbsorbPointer(
                  absorbing: widget.saving,
                  child: scrolling,
                ),
              ),
            ),
            if (footer) ...[
              const Divider(),
              Padding(
                padding: EdgeInsets.fromLTRB(inset, 8, inset, 12),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: SizedBox(
                    width: width < 600 ? double.infinity : null,
                    child: widget.action,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sidebar = widget.sidebar;
    if (widget.back case (final tooltip, final onBack)) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 18, 8),
            child: Row(
              spacing: 10,
              children: [
                IconButton(
                  tooltip: tooltip,
                  onPressed: onBack,
                  focusNode: _backFocus,
                  icon: const BackButtonIcon(),
                ),
                Expanded(
                  child: Semantics(
                    container: true,
                    header: true,
                    child: Text(widget.title, style: sectionHeadingStyle),
                  ),
                ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final sidebarWidth =
                    sidebar != null && constraints.maxWidth >= 590
                    ? (constraints.maxWidth * .29).clamp(180.0, 265.0)
                    : 0.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _body(
                        constraints.maxWidth -
                            sidebarWidth -
                            (sidebarWidth > 0 ? 1 : 0),
                      ),
                    ),
                    if (sidebarWidth > 0) ...[
                      const VerticalDivider(width: 1),
                      SizedBox(width: sidebarWidth, child: sidebar),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      );
    }

    final media = MediaQuery.of(context);
    final visibleHeight =
        media.size.height - media.viewInsets.bottom - media.padding.vertical;
    // Keep space for the active input when the fixed footer would crowd it.
    final actions = widget.form == null || visibleHeight >= 220
        ? _PlanActionLayout.footer
        : media.size.width >= 460
        ? _PlanActionLayout.toolbar
        : _PlanActionLayout.scrolling;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        titleTextStyle: contentTitleStyle.copyWith(
          fontSize: 19,
          fontWeight: FontWeight.w700,
        ),
        titleSpacing: 2,
        actions: actions == _PlanActionLayout.toolbar
            ? [
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: widget.action,
                ),
              ]
            : null,
        backgroundColor: paper,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        top: false,
        child: _body(media.size.width, actions: actions),
      ),
    );
  }
}
