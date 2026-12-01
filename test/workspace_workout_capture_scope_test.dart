import 'package:easy/capture/capture_review_sheet.dart';
import 'package:easy/gym_session.dart';
import 'package:easy/main.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workout_plan.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _unresolved = 'After bench press, I stretched';
const _capture =
    '$_unresolved; Work: Task: Send the handoff; '
    'Personal: Task: Return the blue book';

void main() {
  for (final saveNote in [false, true]) {
    testWidgets(
      'mixed capture scopes an unresolved workout as an optional note ($saveNote)',
      (tester) async {
        final preferences = SharedPreferencesAsyncPlatform.instance;
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        addTearDown(
          () => SharedPreferencesAsyncPlatform.instance = preferences,
        );
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final started = DateTime.now().subtract(const Duration(minutes: 10));
        final plan = WorkoutPlan(
          id: 'duplicate-bench',
          name: 'Upper body',
          schedule: WorkoutSchedule(
            kind: WorkoutScheduleKind.once,
            startDate: started,
          ),
          exercises: [
            for (final (id, weight) in [
              ('first-bench', 50.0),
              ('second-bench', 30.0),
            ])
              WorkoutExercise(
                id: id,
                name: 'Bench press',
                kind: WorkoutExerciseKind.strength,
                sets: [WorkoutSet(id: '$id-set', weightKg: weight)],
              ),
          ],
        );
        final initial = GymSession.start(plan: plan, now: started);
        final prefs = SharedPreferencesAsync();
        await prefs.setStringList('easy.gym-sessions.v1', [initial.encode()]);
        await tester.pumpWidget(
          const EasyApp(openStore: openPreferenceWorkspaceStore),
        );
        await tester.pumpAndSettle();
        final store = await openPreferenceWorkspaceStore(
          preferences: prefs,
          readLegacy: () async =>
              throw StateError('Expected the saved workspace'),
        );
        final initialData = WorkspaceData.decode(
          (await store.read()).snapshot.workspaceJson,
        );
        final originalTaskIds = {for (final task in initialData.tasks) task.id};

        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await tap(find.text('Mode'));
        await tap(find.widgetWithText(MenuItemButton, 'Gym'));
        await tap(find.text('Resume'));
        await tap(find.byTooltip('Capture workout or task'));
        final sheet = find.byType(CaptureReviewSheet);
        await tester.enterText(
          find.descendant(of: sheet, matching: find.byType(TextField)),
          _capture,
        );
        await tap(find.widgetWithText(FilledButton, 'Review'));
        final fallback = find.widgetWithText(
          CheckboxListTile,
          'Save as session note',
        );
        expect(tester.widget<CheckboxListTile>(fallback).value, isFalse);
        expect(
          find.textContaining(
            'Choose the exact exercise this entry refers to.',
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: fallback,
            matching: find.textContaining(_unresolved),
          ),
          findsOneWidget,
        );
        expect(find.text('Mark these sets done'), findsNothing);
        expect(
          tester
              .widget<CheckboxListTile>(
                find.widgetWithText(CheckboxListTile, 'Send the handoff'),
              )
              .value,
          isTrue,
        );
        expect(
          tester
              .widget<CheckboxListTile>(
                find.widgetWithText(CheckboxListTile, 'Return the blue book'),
              )
              .value,
          isTrue,
        );
        expect(
          find.widgetWithText(FilledButton, 'Add 2 items'),
          findsOneWidget,
        );
        if (saveNote) await tap(fallback);
        await tap(
          find.widgetWithText(
            FilledButton,
            saveNote ? 'Add 3 items' : 'Add 2 items',
          ),
        );
        expect(sheet, findsNothing);
        expect(find.byType(GymSessionPage), findsOneWidget);

        final saved = (await store.read()).snapshot;
        final result = WorkspaceData.decode(saved.workspaceJson);
        final actual = GymSession.decode(saved.gymSessionJson.single);
        expect(
          {
            for (final task in result.tasks)
              if (!originalTaskIds.contains(task.id)) task.title: task.category,
          },
          {'Send the handoff': 'work', 'Return the blue book': 'personal'},
        );
        expect(
          actual.exercises.map((exercise) => exercise.toJson()),
          initial.exercises.map((exercise) => exercise.toJson()),
        );
        expect(
          actual.progressFor('first-bench', setId: 'first-bench-set'),
          GymProgress.pending,
        );
        expect(
          actual.progressFor('second-bench', setId: 'second-bench-set'),
          GymProgress.pending,
        );
        if (saveNote) {
          final note = actual.entries.single;
          expect(note.captureText, _unresolved);
          expect(note.exerciseId, isNull);
          expect(note.afterExerciseId, isNull);
        } else {
          expect(actual.entries, isEmpty);
        }
        expect(result.captures.single.text, _capture);
        expect(result.captures.single.applied, isTrue);
        await store.close();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
