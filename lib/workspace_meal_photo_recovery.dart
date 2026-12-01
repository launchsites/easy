part of 'main.dart';

const _pendingMealPhotoPrefix = 'easy.nutrition.pending-photo.v1/';

extension _WorkspaceMealPhotoRecovery on _WorkspaceState {
  Future<NutritionData> _commitNutritionMeal(
    NutritionMeal? previous,
    NutritionMeal? updated,
  ) async {
    if (previous == null) {
      final meal = updated!;
      if (!meal.draft || meal.photo == null) return _insertNutritionMeal(meal);
      final key = '$_pendingMealPhotoPrefix${meal.id}';
      try {
        await _legacyPreferences.setString(key, jsonEncode(meal.toJson()));
      } on Object {
        // The workspace can still accept the draft if preferences are unavailable.
      }
      final saved = await _insertNutritionMeal(meal);
      await _clearPendingMealPhoto(key);
      return saved;
    }
    final id = previous.id;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (!await _refreshSavedWorkspace() ||
          !_allows(EasyFeature.nutrition) ||
          !identical(_data, _savedWorkspace)) {
        throw StateError('The workspace is busy.');
      }
      final workspace = _data;
      final saved = _nutritionData();
      final current = saved.meals.where((meal) => meal.id == id).firstOrNull;
      final encoded = jsonEncode(current?.toJson());
      if (encoded == jsonEncode(updated?.toJson())) return saved;
      if (encoded != jsonEncode(previous.toJson())) {
        throw const FormatException(
          'This meal changed in another window. Your edits are still here.',
        );
      }
      final meals = updated == null
          ? saved.meals.where((meal) => meal.id != id).toList()
          : _upsert(saved.meals, updated, (meal) => meal.id);
      final next = saved.copyWith(meals: meals);
      try {
        await _commitReviewedData(
          workspace,
          workspace.withSection(_nutritionKey, next.toJson()),
        );
        return next;
      } on WorkspaceRevisionConflict {
        if (attempt == 2) rethrow;
      }
    }
    throw StateError('Could not save the meal.');
  }

  Future<NutritionData> _insertNutritionMeal(NutritionMeal meal) async {
    if (_reviewSaving) await _pendingSave;
    if (!mounted || _reviewSaving) throw StateError('The workspace is busy.');
    _setWorkspaceState(() => _reviewSaving = true);
    final operation = _pendingSave.then((_) async {
      try {
        if (!mounted ||
            !_allows(EasyFeature.nutrition) ||
            !identical(_data, _savedWorkspace) ||
            !identical(_gymSessions, _savedGymSessions) ||
            !identical(_workoutPlans, _savedWorkoutPlans)) {
          throw StateError('The workspace is busy.');
        }
        final saved = await _store!.save(
          WorkspaceMutation.addNutritionMeal(meal.toJson()),
          operationId: 'meal-add/${meal.id}',
        );
        final document =
            jsonDecode(saved.snapshot.workspaceJson) as Map<String, dynamic>;
        final raw = document[_nutritionKey] as Map<String, dynamic>?;
        final data = raw == null
            ? NutritionData()
            : NutritionData.fromJson(raw);
        if (mounted && saved.revision != _persistedRevision) {
          try {
            await _loadRevision(saved);
          } on Object {
            if (mounted) {
              _inform('Meal saved. Reopen Easy to refresh the workspace.');
            }
          }
        }
        return data;
      } finally {
        if (mounted) _setWorkspaceState(() => _reviewSaving = false);
      }
    });
    _pendingSave = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  Future<void> _clearPendingMealPhoto(String key) async {
    try {
      await _legacyPreferences.remove(key);
    } on Object {
      // Replaying the same store operation cannot recreate an already-saved meal.
    }
  }

  Future<NutritionMeal?> _recoverPendingMealPhotos() async {
    final Set<String> keys;
    try {
      keys = await _legacyPreferences.getKeys();
    } on Object {
      return null;
    }
    NutritionMeal? latest;
    for (final key in keys.where(
      (key) => key.startsWith(_pendingMealPhotoPrefix),
    )) {
      if (!mounted || !_allows(EasyFeature.nutrition)) break;
      try {
        final raw = await _legacyPreferences.getString(key);
        if (raw == null) continue;
        final meal = NutritionMeal.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (key != '$_pendingMealPhotoPrefix${meal.id}' ||
            !meal.draft ||
            meal.photo == null) {
          continue;
        }
        final data = await _insertNutritionMeal(meal);
        await _clearPendingMealPhoto(key);
        final restored = data.meals
            .where((entry) => entry.id == meal.id && entry.draft)
            .firstOrNull;
        if (restored != null &&
            (latest == null || restored.eatenAt.isAfter(latest.eatenAt))) {
          latest = restored;
        }
      } on Object {
        // Leave each incomplete journal entry available on a later visit.
      }
    }
    return latest;
  }

  bool get _canRecoverMealPhoto =>
      mounted &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      _allows(EasyFeature.nutrition) &&
      _allows(EasyFeature.captureMedia);

  Future<void> _recoverMealPhoto() {
    if (!_canRecoverMealPhoto) return Future.value();
    return _mealPhotoRecoveryRun ??= _restoreMealPhoto().whenComplete(() {
      _mealPhotoRecoveryRun = null;
    });
  }

  Future<void> _restoreMealPhoto() async {
    final recovery = _mealPhotoRecovery ??= AndroidMealPhotoRecovery(
      openAttachments: _openAttachments,
      commitDraft: _saveRecoveredMealPhoto,
    );
    try {
      final meal = await recovery.recover();
      if (!mounted) return;
      if (meal != null && _canRecoverMealPhoto) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Meal photo recovered.'),
            action: SnackBarAction(
              label: 'Review',
              onPressed: () => _openNutrition(day: meal.eatenAt.toLocal()),
            ),
          ),
        );
      }
    } on Object {
      if (mounted && _canRecoverMealPhoto) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'The previous meal photo could not be recovered.',
            ),
            action: SnackBarAction(
              label: 'Retry',
              onPressed: _recoverMealPhoto,
            ),
          ),
        );
      }
    }
  }

  Future<bool> _saveRecoveredMealPhoto(NutritionMeal meal) async {
    if (!_canRecoverMealPhoto) throw StateError('The meal log is unavailable.');
    final workspace = _data;
    final nutrition = _nutritionData();
    final existing = nutrition.meals
        .where((item) => item.id == meal.id)
        .firstOrNull;
    if (existing != null) {
      if (existing.photo?.id != meal.photo?.id) {
        throw StateError('The recovered draft changed.');
      }
      return false;
    }
    final changed = nutrition.copyWith(meals: [...nutrition.meals, meal]);
    await _commitReviewedData(
      workspace,
      workspace.withSection(_nutritionKey, changed.toJson()),
      operationId: meal.id,
    );
    return true;
  }
}
