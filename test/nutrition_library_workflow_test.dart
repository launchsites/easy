import 'package:easy/list_pages.dart';
import 'package:easy/main.dart';
import 'package:easy/nutrition/nutrition_model.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('food and recipe saves merge against the current workspace', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final originalPlatform = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(
      () => SharedPreferencesAsyncPlatform.instance = originalPlatform,
    );
    final food = NutritionFood(
      id: 'ingredients-rice',
      name: 'Rice',
      referenceAmount: 100,
      referenceUnit: NutritionUnit.grams,
      values: const NutritionValues(energyKcal: 130),
    );
    final recipe = NutritionRecipe(
      id: 'rice-batch',
      name: 'Rice batch',
      servings: 2,
      ingredients: [
        NutritionPortion(food: food, amount: 200, unit: NutritionUnit.grams),
      ],
    );
    final data = WorkspaceData(events: [], tasks: [], notes: []).withSection(
      workspaceNutritionSection,
      NutritionData(foods: [food], recipes: [recipe]).toJson(),
    );
    Future<WorkspaceStore> openStore() => openPreferenceWorkspaceStore(
      preferences: SharedPreferencesAsync(),
      key: 'easy.test.nutrition-library',
      readLegacy: () async => WorkspaceSnapshot(
        workspaceJson: data.encode(),
        gymSessionJson: const [],
        workoutPlanJson: const [],
      ),
    );
    final other = await openStore();
    final app = EasyApp(
      openStore: ({required preferences, required readLegacy}) => openStore(),
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();

    Future<void> tap(Finder item) async {
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    Future<void> enter(String label, String text) async {
      final field = find.widgetWithText(TextField, label);
      await tester.ensureVisible(field);
      await tester.enterText(field, text);
      await tester.pumpAndSettle();
    }

    NutritionData nutrition(WorkspaceData workspace) => NutritionData.fromJson(
      workspace.sections[workspaceNutritionSection] as Map<String, dynamic>,
    );

    await tap(find.text('Mode'));
    await tap(find.widgetWithText(MenuItemButton, 'Health'));
    await tap(find.text('Meal log'));
    await tap(find.text('Foods'));
    await tap(find.text('New food'));
    await enter('Food name', 'Cooked oats');
    const task = TaskItem(
      id: 'independent-task',
      title: 'Check the cupboard',
      category: 'personal',
    );
    final independentTask = await other.save(
      WorkspaceMutation.workspace(data.copyWith(tasks: [task]).encode()),
    );
    await tap(find.text('Save food'));
    expect(find.text('Cooked oats'), findsOneWidget);
    expect(find.text('Save food'), findsNothing);
    final firstSave = await other.read();
    expect(firstSave.revision, independentTask.revision + 1);
    final firstData = WorkspaceData.decode(firstSave.snapshot.workspaceJson);
    expect(firstData.tasks.single.id, task.id);
    expect(firstData.tasks.single.title, task.title);
    expect(firstData.tasks.single.category, task.category);
    expect(nutrition(firstData).foods.map((item) => item.name), [
      'Rice',
      'Cooked oats',
    ]);

    await tap(find.text('Cooked oats'));
    await enter('Food name', 'My oats change');
    final firstNutrition = nutrition(firstData);
    final externalName = NutritionFood.fromJson({
      ...firstNutrition.foods.last.toJson(),
      'name': 'Current oats from another window',
    });
    final concurrentFood = await other.save(
      WorkspaceMutation.workspace(
        firstData
            .withSection(
              workspaceNutritionSection,
              firstNutrition.copyWith(foods: [food, externalName]).toJson(),
            )
            .encode(),
      ),
      expectedRevision: firstSave.revision,
    );
    await tap(find.text('Save food'));
    expect(find.text('My oats change'), findsOneWidget);
    expect(
      find.textContaining('This food changed in another window'),
      findsOneWidget,
    );
    expect((await other.read()).revision, concurrentFood.revision);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(externalName.name), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tap(find.byTooltip('Saved recipes'));
    await tap(find.byTooltip('Edit Rice batch'));
    await enter('Recipe name', 'Double rice batch');
    final concurrentData = WorkspaceData.decode(
      concurrentFood.snapshot.workspaceJson,
    );
    final meal = NutritionMeal(
      id: 'independent-meal',
      name: 'Lunch meal',
      eatenAt: DateTime.now(),
      draft: true,
    );
    final separateMeal = await other.save(
      WorkspaceMutation.workspace(
        concurrentData
            .withSection(
              workspaceNutritionSection,
              nutrition(concurrentData).copyWith(meals: [meal]).toJson(),
            )
            .encode(),
      ),
      expectedRevision: concurrentFood.revision,
    );
    await tap(find.text('Save recipe'));
    expect(find.text('Double rice batch'), findsOneWidget);
    final finalSave = await other.read();
    expect(finalSave.revision, separateMeal.revision + 1);
    final saved = nutrition(
      WorkspaceData.decode(finalSave.snapshot.workspaceJson),
    );
    expect(saved.meals.single.toJson(), meal.toJson());
    expect(saved.foods.last.toJson(), externalName.toJson());
    expect(saved.recipes.single.toJson(), {
      ...recipe.toJson(),
      'name': 'Double rice batch',
    });
    expect(tester.takeException(), isNull);
    await other.close();
  });
}
