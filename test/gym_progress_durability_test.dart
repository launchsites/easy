import 'package:easy/gym_session.dart';
import 'package:easy/main.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workout_plan.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('live actuals and Finish keep records saved in another window', (
    tester,
  ) async {
    final (store, _) = await _openWorkout(tester);
    final base = await store.read();
    final peer = await store.save(
      WorkspaceMutation.addRecord(WorkspaceRecordCollection.tasks, {
        'id': 'from-second-window',
        'title': 'Send the studio schedule',
        'category': 'work',
        'done': false,
      }),
      expectedRevision: base.revision,
    );
    await _markRowDone(tester);

    final logged = await store.read();
    expect(logged.revision, peer.revision + 1);
    final stored = _session(logged);
    expect(stored.progressFor('row'), GymProgress.done);
    expect(stored.plannedExercise('row')?.minutes, 6);
    expect(logged.snapshot.workspaceJson, peer.snapshot.workspaceJson);

    final peerAgain = await store.save(
      WorkspaceMutation.addRecord(WorkspaceRecordCollection.notes, {
        'id': 'note-from-second-window',
        'title': 'Schedule notes',
        'body': 'Follow up next week.',
        'updated': DateTime.now().toUtc().toIso8601String(),
      }),
      expectedRevision: logged.revision,
    );
    await _finish(tester);
    final finished = await store.read();
    expect(finished.revision, peerAgain.revision + 1);
    expect(_session(finished).finished, isTrue);
    expect(_session(finished).progressFor('row'), GymProgress.done);
    final workspace = WorkspaceData.decode(finished.snapshot.workspaceJson);
    expect(workspace.tasks.single.title, 'Send the studio schedule');
    expect(workspace.notes.single.body, 'Follow up next week.');
  });

  testWidgets(
    'a peer edit to the same workout is kept through progress and Finish',
    (tester) async {
      final (store, session) = await _openWorkout(tester);
      final base = await store.read();
      final competitor = session.withCapturedEntry(
        GymLogEntry(
          id: 'second-window-entry',
          title: 'Stretched first',
          loggedAt: DateTime.now(),
        ),
      );
      final peer = await store.save(
        WorkspaceMutation.gymSessions([competitor.encode()]),
        expectedRevision: base.revision,
      );

      await _markRowDone(tester);
      expect(_rowControl('Clear done for Row'), findsOneWidget);
      final afterProgress = await store.read();
      expect(afterProgress.revision, peer.revision);
      expect(afterProgress.snapshot.gymSessionJson, [competitor.encode()]);

      await _finish(tester);
      expect(find.textContaining('could not be saved'), findsOneWidget);
      expect(find.text('Session complete'), findsNothing);
      expect(_rowControl('Clear done for Row'), findsOneWidget);
      final afterFinish = await store.read();
      expect(afterFinish.revision, peer.revision);
      expect(afterFinish.snapshot.gymSessionJson, [competitor.encode()]);
    },
  );
}

GymSession _session(WorkspaceRevision revision) =>
    GymSession.decode(revision.snapshot.gymSessionJson.single);

Finder _rowControl(String label) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == label,
);

Future<void> _markRowDone(WidgetTester tester) async {
  final completed = _rowControl('Mark Row done');
  await tester.ensureVisible(completed);
  await tester.tap(completed.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _finish(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(TextButton, 'Finish').hitTestable());
  await tester.pumpAndSettle();
}

Future<(WorkspaceStore, GymSession)> _openWorkout(WidgetTester tester) async {
  final originalPreferences = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  addTearDown(
    () => SharedPreferencesAsyncPlatform.instance = originalPreferences,
  );
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final now = DateTime.now();
  final session = GymSession.start(
    now: now,
    plan: WorkoutPlan(
      id: 'plan',
      name: 'Tuesday training',
      schedule: WorkoutSchedule(kind: WorkoutScheduleKind.once, startDate: now),
      exercises: [
        WorkoutExercise(
          id: 'row',
          name: 'Row',
          kind: WorkoutExerciseKind.cardio,
          minutes: 6,
        ),
      ],
    ),
  );
  late WorkspaceStore store;
  await tester.pumpWidget(
    EasyApp(
      openStore: ({required preferences, required readLegacy}) async =>
          store = await openPreferenceWorkspaceStore(
            preferences: preferences,
            key: 'easy.test.gym-progress-durability',
            readLegacy: () async => WorkspaceSnapshot(
              workspaceJson: WorkspaceData(
                events: [],
                tasks: [],
                notes: [],
              ).encode(),
              gymSessionJson: [session.encode()],
              workoutPlanJson: [],
            ),
          ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Mode'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(MenuItemButton, 'Gym'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Resume').hitTestable());
  await tester.pumpAndSettle();
  return (store, session);
}
