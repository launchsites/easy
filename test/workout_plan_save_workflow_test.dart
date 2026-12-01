import 'dart:async';
import 'dart:convert';

import 'package:easy/main.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/task_model.dart';
import 'package:easy/workout_plan.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

const _key = 'easy.test.workout-plan-save';
const _originalName = 'Upper body';
const _draftName = 'Upper body with the studio team';
const _otherName = 'Recovery workout';
final _name = find.widgetWithText(TextFormField, 'Workout name');

void main() {
  for (final size in [const Size(1440, 900), const Size(320, 650)]) {
    testWidgets(
      'failed workout save retains the draft and rebases on retry at $size',
      (tester) async {
        final fixture = await _open(tester, size);
        await tester.enterText(_name, _draftName);
        await tester.pumpAndSettle();
        final before = await fixture.store.read();
        final gate = fixture.preferences.blockWrite = Completer<void>();
        fixture.preferences.rejectWrite = true;
        await tester.tap(find.text('Save workout').hitTestable());
        await tester.pump();
        try {
          expect(find.text('Saving workout…'), findsOneWidget);
          expect(_nameText(tester), _draftName);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(_name, findsOneWidget);
          expect(find.text('Discard changes?'), findsNothing);
        } finally {
          gate.complete();
          await tester.pumpAndSettle();
        }
        final rejected = await fixture.store.read();
        expect(rejected.revision, before.revision);
        expect(
          rejected.snapshot.workoutPlanJson,
          before.snapshot.workoutPlanJson,
        );
        expect(
          find.text(
            'The workout could not be saved. Your edits are still here.',
          ),
          findsOneWidget,
        );
        expect(_nameText(tester), _draftName);
        expect(
          Focus.of(tester.element(find.text('Retry save'))).hasPrimaryFocus,
          isTrue,
        );

        final current = WorkspaceData.decode(before.snapshot.workspaceJson);
        final changedWorkspace = current.copyWith(
          tasks: const [
            TaskItem(
              id: 'other-task',
              title: 'New in the other window',
              category: 'work',
            ),
          ],
        );
        final foreign = _plan('recovery', 'Updated recovery routine');
        final existingRaw = jsonEncode({
          ...foreign.toJson(),
          'futurePlanField': {'keep': true},
        });
        final external = await fixture.store.save(
          WorkspaceMutation.replace(
            WorkspaceSnapshot(
              workspaceJson: changedWorkspace.encode(),
              gymSessionJson: before.snapshot.gymSessionJson,
              workoutPlanJson: [
                before.snapshot.workoutPlanJson.first,
                existingRaw,
              ],
            ),
          ),
          expectedRevision: before.revision,
        );
        await _press(tester, 'Retry save');
        expect(_name, findsNothing);
        expect(find.text(_draftName), findsOneWidget);
        expect(find.text(foreign.name), findsOneWidget);
        final saved = await fixture.store.read();
        expect(saved.revision, external.revision + 1);
        expect(saved.snapshot.workspaceJson, external.snapshot.workspaceJson);
        expect(saved.snapshot.gymSessionJson, external.snapshot.gymSessionJson);
        expect(saved.snapshot.workoutPlanJson.last, existingRaw);
        expect(
          _plans(saved).first.encode(),
          fixture.plan.copyWith(name: _draftName).encode(),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a same-plan conflict saves a new workout only after review', (
    tester,
  ) async {
    final fixture = await _open(tester, const Size(750, 650));
    await tester.enterText(_name, _draftName);
    await tester.pumpAndSettle();
    final firstRemote = fixture.plan.copyWith(
      name: 'Workout from the other window',
    );
    final before = await fixture.store.read();
    final external = await _replacePlan(fixture.store, before, firstRemote);
    await _press(tester, 'Save workout');
    expect(_nameText(tester), _draftName);
    expect(
      find.text(
        'This workout changed in another window. Your edits are still here.',
      ),
      findsOneWidget,
    );
    expect((await fixture.store.read()).revision, external.revision);

    await _press(tester, 'Review saved workout');
    final modal = find.byType(AlertDialog);
    expect(
      find.descendant(of: modal, matching: find.text(firstRemote.name)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: modal, matching: find.text(_draftName)),
      findsOneWidget,
    );
    await _press(tester, 'Keep editing');
    expect(_nameText(tester), _draftName);
    expect((await fixture.store.read()).revision, external.revision);

    await _press(tester, 'Review saved workout');
    final latest = fixture.plan.copyWith(
      name: 'Newer plan saved during review',
    );
    final second = await _replacePlan(fixture.store, external, latest);
    await _press(tester, 'Save as new workout');
    final saved = await fixture.store.read();
    expect(saved.revision, second.revision + 1);
    expect(_name, findsNothing);
    expect(
      saved.snapshot.workoutPlanJson.take(2),
      second.snapshot.workoutPlanJson,
    );
    final copy = _plans(saved).last;
    expect(copy.id, isNot(fixture.plan.id));
    expect(
      copy.encode(),
      fixture.plan.copyWith(id: copy.id, name: _draftName).encode(),
    );
    expect(find.text(latest.name), findsOneWidget);
    expect(find.text(_draftName), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale deletion can review and keep the current saved workout', (
    tester,
  ) async {
    final fixture = await _open(tester, const Size(1440, 900));
    final remote = fixture.plan.copyWith(
      name: 'Plan that changed before deletion',
    );
    final before = await fixture.store.read();
    final external = await _replacePlan(fixture.store, before, remote);
    await _press(tester, 'Delete workout plan');
    await _press(tester, 'Delete');
    expect(_nameText(tester), _originalName);
    await _press(tester, 'Review saved workout');
    expect(find.text(remote.name), findsWidgets);
    expect(find.text('Save as new workout'), findsNothing);
    await _press(tester, 'Keep saved workout');
    expect(_name, findsNothing);
    expect(find.text(remote.name), findsOneWidget);
    final head = await fixture.store.read();
    expect(head.revision, external.revision);
    expect(head.snapshot.workoutPlanJson, external.snapshot.workoutPlanJson);
    expect(tester.takeException(), isNull);
  });

  testWidgets('retry recognizes a workout saved before its receipt was lost', (
    tester,
  ) async {
    final fixture = await _open(tester, const Size(750, 650));
    final before = await fixture.store.read();
    await tester.enterText(_name, _draftName);
    await tester.pumpAndSettle();
    fixture.preferences.loseReceipt = true;
    await _press(tester, 'Save workout');
    expect(_nameText(tester), _draftName);
    expect(find.text('Retry save'), findsOneWidget);
    final written = await fixture.store.read();
    expect(written.revision, before.revision + 1);
    expect(_plans(written).first.name, _draftName);

    await _press(tester, 'Retry save');
    expect(_name, findsNothing);
    expect(find.text(_draftName), findsOneWidget);
    final acknowledged = await fixture.store.read();
    expect(acknowledged.revision, written.revision);
    expect(
      acknowledged.snapshot.workoutPlanJson,
      written.snapshot.workoutPlanJson,
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(568, 320), const Size(320, 568)]) {
    testWidgets(
      'workout input stays visible with 130px above the keyboard at $size',
      (tester) async {
        final fixture = await _open(tester, size);
        final before = await fixture.store.read();
        await tester.enterText(_name, _draftName);
        await tester.pump();
        tester.view.viewInsets = FakeViewPadding(bottom: size.height - 130);
        addTearDown(tester.view.resetViewInsets);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (final scale in [1.0, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await tester.pumpAndSettle();
          expect(_name.hitTestable(), findsOneWidget);
          expect(_nameText(tester), _draftName);
          final editable = find.descendant(
            of: _name,
            matching: find.byType(EditableText),
          );
          expect(tester.getBottomRight(editable).dy, lessThanOrEqualTo(130));
        }
        final save = find.text('Save workout');
        if (size.width == 320) await tester.ensureVisible(save);
        expect(save.hitTestable(), findsOneWidget);
        await tester.tap(save);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        final saved = await fixture.store.read();
        expect(saved.revision, before.revision + 1);
        expect(_plans(saved).first.name, _draftName);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

typedef _Fixture = ({
  WorkspaceStore store,
  _ControlledPreferences preferences,
  WorkoutPlan plan,
});

Future<_Fixture> _open(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final previous = SharedPreferencesAsyncPlatform.instance;
  final prefs = _ControlledPreferences();
  SharedPreferencesAsyncPlatform.instance = prefs;
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  final plan = _plan('target', _originalName);
  final neighbor = _plan('recovery', _otherName);
  late WorkspaceStore store;
  await tester.pumpWidget(
    EasyApp(
      openStore: ({required preferences, required readLegacy}) async =>
          store = await openPreferenceWorkspaceStore(
            preferences: preferences,
            key: _key,
            readLegacy: () async => WorkspaceSnapshot(
              workspaceJson: WorkspaceData(
                events: [],
                tasks: [],
                notes: [],
              ).encode(),
              gymSessionJson: const [],
              workoutPlanJson: [plan.encode(), neighbor.encode()],
            ),
          ),
    ),
  );
  await tester.pumpAndSettle();
  if (size.width < 720) {
    await _press(tester, 'Mode');
    await tester.tap(find.widgetWithText(MenuItemButton, 'Gym'));
  } else {
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == 'Gym',
      ),
    );
  }
  await tester.pumpAndSettle();
  await _press(tester, 'Plans');
  await _press(tester, _originalName);
  expect(_name, findsOneWidget);
  return (store: store, preferences: prefs, plan: plan);
}

WorkoutPlan _plan(String id, String name) => WorkoutPlan(
  id: id,
  name: name,
  schedule: WorkoutSchedule(
    kind: WorkoutScheduleKind.once,
    startDate: DateTime(2026, 12, 1),
  ),
  exercises: [
    WorkoutExercise(
      id: '$id-exercise',
      name: 'Press',
      kind: WorkoutExerciseKind.strength,
      sets: [WorkoutSet(id: '$id-set', weightKg: 42.75, reps: 7)],
    ),
  ],
);

List<WorkoutPlan> _plans(WorkspaceRevision revision) =>
    revision.snapshot.workoutPlanJson.map(WorkoutPlan.decode).toList();

Future<WorkspaceRevision> _replacePlan(
  WorkspaceStore store,
  WorkspaceRevision before,
  WorkoutPlan plan,
) => store.save(
  WorkspaceMutation.workoutPlans([
    plan.encode(),
    before.snapshot.workoutPlanJson.last,
  ]),
  expectedRevision: before.revision,
);

String _nameText(WidgetTester tester) => tester
    .widget<EditableText>(
      find.descendant(of: _name, matching: find.byType(EditableText)),
    )
    .controller
    .text;

Future<void> _press(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

final class _ControlledPreferences extends InMemorySharedPreferencesAsync {
  _ControlledPreferences() : super.empty();

  bool rejectWrite = false;
  bool loseReceipt = false;
  Completer<void>? blockWrite;

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async {
    if (key == _key) {
      if (blockWrite case final gate?) {
        blockWrite = null;
        await gate.future;
      }
      if (rejectWrite) {
        rejectWrite = false;
        throw StateError('Synthetic workout save failure');
      }
    }
    final written = await super.setString(key, value, options);
    if (key == _key && loseReceipt) {
      loseReceipt = false;
      throw StateError('Synthetic lost workout save receipt');
    }
    return written;
  }
}
