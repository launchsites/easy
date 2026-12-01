import 'workout_plan.dart';

typedef WorkoutPlanEdit = ({
  WorkoutPlan? original,
  WorkoutPlan plan,
  bool removed,
});

typedef SaveWorkoutPlan = Future<WorkoutPlanSaveResult> Function(
  WorkoutPlanEdit edit,
);

final class WorkoutPlanConflict {
  const WorkoutPlanConflict(this.savedPlan);

  /// Null when a plan used by the editor was removed in another window.
  final WorkoutPlan? savedPlan;
}

final class WorkoutPlanSaveResult {
  const WorkoutPlanSaveResult.saved(List<WorkoutPlan> this.plans)
    : message = null,
      conflict = null;

  const WorkoutPlanSaveResult.failed(String this.message)
    : plans = null,
      conflict = null;

  const WorkoutPlanSaveResult.conflict(
    List<WorkoutPlan> this.plans,
    WorkoutPlanConflict this.conflict,
  ) : message =
          'This workout changed in another window. Your edits are still here.';

  final List<WorkoutPlan>? plans;
  final String? message;
  final WorkoutPlanConflict? conflict;
}
