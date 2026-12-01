part of 'main.dart';

extension _WorkspaceMealPhotoRecovery on _WorkspaceState {
  Future<NutritionData> _commitNutritionMeal(
    NutritionMeal? previous,
    NutritionMeal? updated,
  ) async {
    final id = (previous ?? updated)!.id;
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
      if (encoded != jsonEncode(previous?.toJson())) {
        throw const FormatException(
          'This meal changed in another window. Your edits are still here.',
        );
      }
      final meals = updated == null
          ? saved.meals.where((meal) => meal.id != id).toList()
          : _upsert(saved.meals, updated, (meal) => meal.id);
      final next = saved.copyWith(meals: meals);
      try {
        final previousRevision = _persistedRevision;
        await _commitReviewedData(
          workspace,
          workspace.withSection(_nutritionKey, next.toJson()),
          operationId: previous == null ? id : null,
        );
        if (previous == null && _persistedRevision == previousRevision) {
          // An acknowledged retry can return the head after a later deletion.
          await _loadRevision(await _store!.read());
          final durable = _nutritionData();
          if (!durable.meals.any((meal) => meal.id == id)) {
            throw const FormatException(
              'This meal was removed in another window.',
            );
          }
          return durable;
        }
        return next;
      } on WorkspaceRevisionConflict {
        if (attempt == 2) rethrow;
      }
    }
    throw StateError('Could not save the meal.');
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
