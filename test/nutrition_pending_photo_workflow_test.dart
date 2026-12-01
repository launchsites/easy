import 'dart:convert';

import 'package:easy/list_pages.dart';
import 'package:easy/main.dart';
import 'package:easy/nutrition/nutrition_model.dart';
import 'package:easy/storage/attachment_store.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets(
    'a pending photo survives reopening without resurrecting a deleted meal',
    (tester) async {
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
      final now = DateTime.now();
      final photo = AttachmentRef(
        id: 'a' * 64,
        format: AttachmentFormat.jpeg,
        byteLength: 128,
      );
      final draft = NutritionMeal(
        id: 'recovered-photo',
        name: 'Fresh meal photo',
        eatenAt: DateTime(now.year, now.month, now.day - 2, 12),
        photo: photo,
        draft: true,
      );
      final pantry = NutritionMeal(
        id: 'pantry-meal',
        name: 'Existing meal',
        eatenAt: draft.eatenAt,
        draft: true,
      );
      final record = TaskItem(
        id: 'another-tab-task',
        title: 'Archive the receipt',
        category: 'work',
        date: now,
      );
      const key = 'easy.nutrition.pending-photo.v1/recovered-photo';
      final journal = jsonEncode(draft.toJson());
      final data = WorkspaceData(events: [], tasks: [], notes: []).withSection(
        workspaceNutritionSection,
        NutritionData(meals: [pantry]).toJson(),
      );
      final preferences = SharedPreferencesAsync();
      Future<WorkspaceStore> openStore() => openPreferenceWorkspaceStore(
        preferences: preferences,
        key: 'easy.test.pending-meal-photo',
        readLegacy: () async => WorkspaceSnapshot(
          workspaceJson: data.encode(),
          gymSessionJson: const [],
          workoutPlanJson: const [],
        ),
      );
      final independentStore = await openStore();
      final app = EasyApp(
        openStore: ({required preferences, required readLegacy}) => openStore(),
      );

      Future<void> reopenHealth() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.pumpWidget(app);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mode'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(MenuItemButton, 'Health'));
        await tester.pumpAndSettle();
      }

      await reopenHealth();
      final external = await independentStore.save(
        WorkspaceMutation.workspace(data.copyWith(tasks: [record]).encode()),
      );
      await preferences.setString(key, journal);
      await tester.tap(find.text('Meal log'));
      await tester.pumpAndSettle();
      expect(find.text(draft.name), findsOneWidget);
      expect(find.text(pantry.name), findsOneWidget);
      expect(await preferences.getString(key), isNull);
      final saved = await independentStore.read();
      expect(saved.revision, external.revision + 1);
      final savedData = WorkspaceData.decode(saved.snapshot.workspaceJson);
      final nutrition = NutritionData.fromJson(
        savedData.sections[workspaceNutritionSection] as Map<String, dynamic>,
      );
      expect(nutrition.meals.map((meal) => meal.id), [pantry.id, draft.id]);
      expect(nutrition.meals.last.photo!.toJson(), photo.toJson());
      expect(savedData.tasks.single.id, record.id);

      // A browser can close between accepting the save and clearing the journal.
      await preferences.setString(key, journal);
      final removed = await independentStore.save(
        WorkspaceMutation.workspace(
          savedData.withSection(workspaceNutritionSection, null).encode(),
        ),
        expectedRevision: saved.revision,
      );
      await reopenHealth();
      await tester.tap(find.text('Meal log'));
      await tester.pumpAndSettle();
      final afterRetry = await independentStore.read();
      expect(afterRetry.revision, removed.revision);
      expect(afterRetry.snapshot.workspaceJson, removed.snapshot.workspaceJson);
      expect(await preferences.getString(key), isNull);
      expect(find.text(draft.name), findsNothing);
      expect(tester.takeException(), isNull);
      await independentStore.close();
    },
  );
}
