part of 'main.dart';

extension _WorkspaceWorkoutPlanEdit on _WorkspaceState {
  Future<WorkoutPlanSaveResult> _saveWorkoutPlan(WorkoutPlanEdit edit) async {
    if (_reviewSaving) await _pendingSave;
    if (!mounted || _reviewSaving) {
      return const WorkoutPlanSaveResult.failed(
        'Another change is being saved. Try again in a moment.',
      );
    }
    _setWorkspaceState(() => _reviewSaving = true);
    final operation = _pendingSave.then((_) async {
      List<WorkoutPlan>? acknowledged;
      try {
        if (!mounted ||
            !identical(_data, _savedWorkspace) ||
            !identical(_gymSessions, _savedGymSessions) ||
            !identical(_workoutPlans, _savedWorkoutPlans)) {
          return const WorkoutPlanSaveResult.failed(
            'Another change in this window has not saved. Your edits are still here.',
          );
        }
        final store = _store!;
        for (var attempt = 0; attempt < 3; attempt++) {
          final head = await store.read();
          if (!mounted) {
            return const WorkoutPlanSaveResult.failed('The editor is closed.');
          }
          final raw = head.snapshot.workoutPlanJson.toList();
          final plans = raw.map(WorkoutPlan.decode).toList();
          final index = plans.indexWhere((plan) => plan.id == edit.plan.id);
          final current = index < 0 ? null : plans[index];
          final currentJson = current?.encode();
          final desiredJson = edit.plan.encode();

          // The latest document may already contain the exact intended edit.
          if (currentJson == (edit.removed ? null : desiredJson)) {
            if (head.revision != _persistedRevision) await _loadRevision(head);
            return WorkoutPlanSaveResult.saved(List.unmodifiable(plans));
          }
          if (currentJson != edit.original?.encode()) {
            if (head.revision != _persistedRevision) await _loadRevision(head);
            return WorkoutPlanSaveResult.conflict(
              List.unmodifiable(plans),
              WorkoutPlanConflict(current),
            );
          }

          if (edit.removed) {
            plans.removeAt(index);
            raw.removeAt(index);
          } else if (index < 0) {
            plans.add(edit.plan);
            raw.add(desiredJson);
          } else {
            plans[index] = edit.plan;
            raw[index] = desiredJson;
          }
          final WorkspaceRevision saved;
          try {
            saved = await store.save(
              WorkspaceMutation.workoutPlans(raw),
              expectedRevision: head.revision,
            );
          } on WorkspaceRevisionConflict {
            continue;
          }
          final savedPlans = acknowledged = List.unmodifiable(plans);
          if (mounted) {
            if (head.revision != _persistedRevision) {
              await _loadRevision(saved);
            } else {
              _setWorkspaceState(() {
                _persistedRevision = saved.revision;
                _workoutPlans = _savedWorkoutPlans = savedPlans;
              });
              _queueTodayFit();
            }
          }
          return WorkoutPlanSaveResult.saved(savedPlans);
        }
        return const WorkoutPlanSaveResult.failed(
          'The workspace changed while saving. Your edits are still here.',
        );
      } on Object {
        if (acknowledged case final plans?) {
          if (mounted) {
            _inform('Workout saved. Reopen Easy to refresh the workspace.');
          }
          return WorkoutPlanSaveResult.saved(plans);
        }
        return const WorkoutPlanSaveResult.failed(
          'The workout could not be saved. Your edits are still here.',
        );
      } finally {
        if (mounted) _setWorkspaceState(() => _reviewSaving = false);
      }
    });
    _pendingSave = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }
}
