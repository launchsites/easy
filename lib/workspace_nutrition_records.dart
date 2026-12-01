part of 'main.dart';

extension _WorkspaceNutritionRecords on _WorkspaceState {
  Future<NutritionData> _commitNutritionFood(
    NutritionFood? previous,
    NutritionFood? updated,
  ) => _saveNutritionRecord(
    previous,
    updated,
    label: 'food',
    identity: (food) => food.id,
    encode: (food) => food.toJson(),
    entries: (data) => data.foods,
    replace: (data, foods) => data.copyWith(foods: foods),
  );

  Future<NutritionData> _commitNutritionRecipe(
    NutritionRecipe? previous,
    NutritionRecipe? updated,
  ) => _saveNutritionRecord(
    previous,
    updated,
    label: 'recipe',
    identity: (recipe) => recipe.id,
    encode: (recipe) => recipe.toJson(),
    entries: (data) => data.recipes,
    replace: (data, recipes) => data.copyWith(recipes: recipes),
  );

  Future<NutritionData> _saveNutritionRecord<T extends Object>(
    T? previous,
    T? updated, {
    required String label,
    required String Function(T) identity,
    required Map<String, Object?> Function(T) encode,
    required List<T> Function(NutritionData) entries,
    required NutritionData Function(NutritionData, List<T>) replace,
  }) async {
    final id = identity((previous ?? updated)!);
    String serialized(T? item) =>
        jsonEncode(item == null ? null : encode(item));
    final earlier = serialized(previous);
    final intended = serialized(updated);
    for (var attempt = 0; attempt < 3; attempt++) {
      if (!await _refreshSavedWorkspace() ||
          !_allows(EasyFeature.nutrition) ||
          !identical(_data, _savedWorkspace)) {
        throw StateError('The workspace is busy.');
      }
      final workspace = _data;
      final saved = _nutritionData();
      final records = entries(saved);
      final current = records.where((item) => identity(item) == id).firstOrNull;
      final latest = serialized(current);
      if (latest == intended) return saved;
      if (latest != earlier) {
        throw NutritionRecordConflict(
          'This $label changed in another window. Your edits are still here.',
          saved,
        );
      }
      final next = replace(
        saved,
        updated == null
            ? records.where((item) => identity(item) != id).toList()
            : _upsert(records, updated, identity),
      );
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
    throw StateError('Could not save the $label.');
  }
}
