import 'package:easy/calendar_page.dart';
import 'package:easy/gym_mode_ui.dart';
import 'package:easy/gym_session.dart';
import 'package:easy/list_pages.dart';
import 'package:easy/main.dart';
import 'package:easy/mobile_home.dart';
import 'package:easy/nutrition/nutrition.dart';
import 'package:easy/orbit_navigation.dart';
import 'package:easy/quick_capture.dart';
import 'package:easy/record_editor.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workout_plan.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  });

  testWidgets('Mobile capture saves a task and opens its details', (
    tester,
  ) async {
    _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(
      const EasyApp(openStore: openPreferenceWorkspaceStore),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MobileHome), findsOneWidget);
    expect(find.text('Note to self'), findsOneWidget);
    await _pickMode(tester, 'Work');
    await _openMobileDestination(tester, 'Tasks');

    const title = 'Parcel collection';
    await tester.tap(find.byTooltip('Add item'));
    await tester.pumpAndSettle();
    final capture = find.byType(QuickCapture);
    await _submitCapture(tester, title, 'Add task');
    expect(capture, findsNothing);
    final editor = find.byType(RecordEditor);
    final task = find.text(title);
    expect(task, findsOneWidget);

    await _openMobileDestination(tester, 'Today');
    expect(
      find.descendant(
        of: find.byType(MobileHome),
        matching: find.text('Tasks'),
      ),
      findsOneWidget,
    );
    expect(task, findsOneWidget);

    await _openMobileDestination(tester, 'Tasks');
    expect(find.byType(TasksPage), findsOneWidget);
    await tester.ensureVisible(task);
    await tester.tap(task);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Edit'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: editor, matching: task), findsOneWidget);

    // Create a fresh workspace state backed by the same local store.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      const EasyApp(openStore: openPreferenceWorkspaceStore),
    );
    await tester.pumpAndSettle();
    await _openMobileDestination(tester, 'Tasks');
    expect(find.byType(TasksPage), findsOneWidget);
    expect(task, findsOneWidget);
  });

  testWidgets('Mobile calendar date and capture have separate actions', (
    tester,
  ) async {
    _setViewport(tester, const Size(320, 568));
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        const EasyApp(openStore: openPreferenceWorkspaceStore),
      );
      await tester.pumpAndSettle();
      await _openMobileDestination(tester, 'Calendar');

      final calendar = find.byType(CalendarPage);
      final localizations = MaterialLocalizations.of(tester.element(calendar));
      final label = localizations.formatFullDate(DateTime.now());
      final date = find.bySemanticsLabel(label);
      final add = find.byTooltip('Add item');
      expect(date, findsOneWidget);
      expect(add, findsOneWidget);
      final dateNode = tester.getSemantics(date);
      final addNode = tester.getSemantics(add);
      expect(dateNode.rect.height, lessThan(120));
      expect(addNode.parent, isNot(same(dateNode)));
      expect(addNode.getSemanticsData().tooltip, 'Add item');
      expect(
        dateNode.getSemanticsData().hasAction(SemanticsAction.focus),
        isTrue,
      );
      expect(
        addNode.getSemanticsData().hasAction(SemanticsAction.focus),
        isTrue,
      );
    } finally {
      semantics.dispose();
    }

    await tester.tap(find.byKey(const ValueKey('calendar-date')));
    await tester.pumpAndSettle();
    expect(find.text('14-day agenda'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add item'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add event'), findsOneWidget);
  });

  testWidgets(
    'Landscape Calendar stays stable while capture uses the keyboard',
    (tester) async {
      _setViewport(tester, const Size(568, 320));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final now = DateTime.now();
      final today = DateUtils.dateOnly(now);
      final snapshot = WorkspaceData(
        tasks: [],
        notes: [],
        events: [
          CalendarEvent(
            id: 'existing-all-day',
            title: 'Preparation window',
            start: today,
            end: DateTime(today.year, today.month, today.day + 1),
            allDay: true,
            category: 'work',
          ),
        ],
      );
      await SharedPreferencesAsync().setString(
        'easy.workspace.v1',
        snapshot.encode(),
      );
      await tester.pumpWidget(
        const EasyApp(openStore: openPreferenceWorkspaceStore),
      );
      await tester.pumpAndSettle();
      await _openMobileDestination(tester, 'Calendar');
      final calendar = find.byType(CalendarPage, skipOffstage: false);
      final height = tester.getSize(calendar).height;
      await tester.tap(find.byTooltip('Add item'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 145);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.getSize(calendar).height, height);
      final entry = find.descendant(
        of: find.byType(QuickCapture),
        matching: find.byType(TextFormField),
      );
      expect(tester.getRect(entry).bottom, lessThanOrEqualTo(175));

      await _submitCapture(tester, 'Walkthrough all day today', 'Add event');
      expect(find.byType(QuickCapture), findsNothing);
      expect(tester.getSize(calendar).height, height);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('Walkthrough'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Capture can send a task to Work while Gym stays focused', (
    tester,
  ) async {
    _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(
      const EasyApp(openStore: openPreferenceWorkspaceStore),
    );
    await tester.pumpAndSettle();
    await _pickMode(tester, 'Gym');
    await tester.tap(find.byTooltip('Add item'));
    await tester.pumpAndSettle();
    final input = find.descendant(
      of: find.byType(QuickCapture),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(input, 'Prepare project handoff');
    await tester.pump();
    await tester.tap(find.byTooltip('Choose category'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Work'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add task'));
    await tester.pumpAndSettle();

    expect(find.byType(GymWorkoutOverview), findsOneWidget);
    expect(find.text('Prepare project handoff'), findsNothing);
    await _pickMode(tester, 'Work');
    expect(find.text('Prepare project handoff'), findsOneWidget);
  });

  testWidgets('Reviewed text adds cross-focus items as one saved batch', (
    tester,
  ) async {
    _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(
      const EasyApp(openStore: openPreferenceWorkspaceStore),
    );
    await tester.pumpAndSettle();
    await _pickMode(tester, 'Gym');
    await tester.tap(find.byTooltip('Add item'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open capture review'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'Work: task: Write handoff; Health: note: Packed lunch ready',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Review'));
    await tester.pumpAndSettle();
    expect(find.text('Write handoff'), findsOneWidget);
    expect(find.text('Packed lunch ready'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Add 2 items'));
    await tester.pumpAndSettle();

    expect(find.byType(GymWorkoutOverview), findsOneWidget);
    await _pickMode(tester, 'Work');
    expect(find.text('Write handoff'), findsOneWidget);
    await _pickMode(tester, 'Health');
    expect(find.text('Packed lunch ready'), findsOneWidget);
  });

  testWidgets(
    'A reviewed activity and meal survive together across focus and restart',
    (tester) async {
      _setViewport(tester, const Size(390, 844));
      const app = EasyApp(openStore: openPreferenceWorkspaceStore);
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      await _pickMode(tester, 'Work');
      await tester.tap(find.byTooltip('Add item'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Open capture review'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'Gym: workout: Pull-ups x8,8; Health: meal: Chicken and rice',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Review'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Workout entry'), findsOneWidget);
      expect(find.textContaining('Meal draft'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Add 2 items'));
      await tester.pumpAndSettle();
      expect(find.text('Work'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      await _pickMode(tester, 'Gym');
      await tester.ensureVisible(find.text('History'));
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('Pull-ups x8,8'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _pickMode(tester, 'Health');
      await tester.tap(find.text('Meal log'));
      await tester.pumpAndSettle();
      expect(find.text('Chicken and rice'), findsOneWidget);
      expect(find.textContaining('· Draft'), findsOneWidget);
    },
  );

  testWidgets(
    'Gym shows the workout while No mode restores the daily overview',
    (tester) async {
      _setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        const EasyApp(openStore: openPreferenceWorkspaceStore),
      );
      await tester.pumpAndSettle();
      expect(find.text('Get the outline out first'), findsOneWidget);
      expect(find.text('Upcoming today'), findsOneWidget);
      expect(find.text('Tasks due today'), findsOneWidget);

      await _pickMode(tester, 'Gym');
      expect(find.text('Keep the warm-up repeatable'), findsOneWidget);
      expect(find.byType(GymWorkoutOverview), findsOneWidget);
      expect(find.text('Upper body'), findsOneWidget);
      expect(find.text('Treadmill'), findsOneWidget);
      expect(find.text('Bench press'), findsOneWidget);
      expect(find.text('Objectives'), findsNothing);
      expect(find.text('Upcoming today'), findsNothing);
      expect(find.text('Log today’s working sets'), findsNothing);
      expect(find.text('Send the project outline'), findsNothing);
      expect(
        tester.widget<MobileModeFrame>(find.byType(MobileModeFrame)).mode,
        'gym',
      );
      expect(find.text('Get the outline out first'), findsNothing);

      await _pickMode(tester, 'No mode');
      expect(find.text('Get the outline out first'), findsOneWidget);
      expect(find.text('Tasks due today'), findsOneWidget);
      expect(find.text('Objectives'), findsNothing);
      expect(
        tester.widget<MobileModeFrame>(find.byType(MobileModeFrame)).mode,
        isNull,
      );
    },
  );

  testWidgets('Finishing today’s workout advances the recurring plan', (
    tester,
  ) async {
    _setViewport(tester, const Size(390, 844));
    final today = DateUtils.dateOnly(DateTime.now());
    final plan = WorkoutPlan(
      id: 'interval-plan',
      name: 'Two-day rotation',
      schedule: WorkoutSchedule(
        kind: WorkoutScheduleKind.interval,
        startDate: today,
        intervalDays: 2,
      ),
      exercises: [
        WorkoutExercise(
          id: 'cardio',
          name: 'Treadmill',
          kind: WorkoutExerciseKind.cardio,
          minutes: 8,
        ),
      ],
    );
    await SharedPreferencesAsync().setStringList('easy.workout-plans.v1', [
      plan.encode(),
    ]);
    await tester.pumpWidget(
      const EasyApp(openStore: openPreferenceWorkspaceStore),
    );
    await tester.pumpAndSettle();
    await _pickMode(tester, 'Gym');
    expect(find.text('Two-day rotation'), findsOneWidget);
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(find.byType(GymSessionPage), findsOneWidget);
    expect(find.text('Treadmill'), findsOneWidget);

    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    if (find.widgetWithText(FilledButton, 'Finish').evaluate().isNotEmpty) {
      await tester.tap(find.widgetWithText(FilledButton, 'Finish'));
      await tester.pumpAndSettle();
    }
    await tester.pageBack();
    await tester.pumpAndSettle();

    final overview = tester.widget<GymWorkoutOverview>(
      find.byType(GymWorkoutOverview),
    );
    final localizations = MaterialLocalizations.of(
      tester.element(find.byType(GymWorkoutOverview)),
    );
    expect(overview.workoutName, 'Two-day rotation');
    expect(overview.canStart, isFalse);
    expect(
      overview.scheduleLabel,
      localizations.formatMediumDate(DateUtils.addDaysToDate(today, 2)),
    );
  });

  testWidgets('Existing notes load and a new note to self survives relaunch', (
    tester,
  ) async {
    _setViewport(tester, const Size(390, 844));
    await SharedPreferencesAsync().setString(
      'easy.workspace.v1',
      '{"events":[],"tasks":[],"notes":['
          '{"id":"legacy","title":"Old note","body":"Still here",'
          '"updated":"2026-01-01T00:00:00.000"}]}',
    );
    await tester.pumpWidget(
      const EasyApp(openStore: openPreferenceWorkspaceStore),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old note'), findsNothing);

    await tester.tap(find.text('Write a note'));
    await tester.pumpAndSettle();
    await _submitCapture(tester, 'Leave time to refine the draft', 'Add note');
    expect(find.text('Leave time to refine the draft'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      const EasyApp(openStore: openPreferenceWorkspaceStore),
    );
    await tester.pumpAndSettle();
    expect(find.text('Leave time to refine the draft'), findsOneWidget);

    await _openMobileDestination(tester, 'Notes');
    expect(find.byType(NotesPage), findsOneWidget);
    expect(find.text('Old note'), findsOneWidget);
  });

  testWidgets('Gym session resumes with its entries after relaunch', (
    tester,
  ) async {
    _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(
      const EasyApp(openStore: openPreferenceWorkspaceStore),
    );
    await tester.pumpAndSettle();
    await _pickMode(tester, 'Gym');
    await tester.tap(find.text('Freestyle'));
    await tester.pumpAndSettle();
    expect(find.byType(GymSessionPage), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Stretch');
    await tester.tap(find.byTooltip('Log entry'));
    await tester.pumpAndSettle();
    expect(find.text('Stretch'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      const EasyApp(openStore: openPreferenceWorkspaceStore),
    );
    await tester.pumpAndSettle();
    await _pickMode(tester, 'Gym');
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(find.text('Stretch'), findsOneWidget);
  });

  testWidgets('Turning Nutrition off hides the tool and retains its records', (
    tester,
  ) async {
    _setViewport(tester, const Size(390, 844));
    final now = DateTime.now();
    final snapshot = WorkspaceData.samples(now).withSection(
      'nutrition',
      NutritionData(
        meals: [
          NutritionMeal(
            id: 'meal',
            name: 'Packed lunch',
            eatenAt: now,
            draft: true,
          ),
        ],
      ).toJson(),
    );
    await SharedPreferencesAsync().setString(
      'easy.workspace.v1',
      snapshot.encode(),
    );
    const app = EasyApp(openStore: openPreferenceWorkspaceStore);
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await _pickMode(tester, 'Health');
    expect(find.text('Meal log'), findsOneWidget);

    Future<void> toggleNutrition() async {
      await _pickMode(tester, 'Settings');
      await tester.tap(find.text('Features'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SwitchListTile, 'Nutrition'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await toggleNutrition();
    expect(find.text('Meal log'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await _pickMode(tester, 'Health');
    expect(find.text('Meal log'), findsNothing);
    await toggleNutrition();
    await tester.tap(find.text('Meal log'));
    await tester.pumpAndSettle();
    expect(find.text('Packed lunch'), findsOneWidget);
  });

  testWidgets('Desktop sidebar opens workspaces and contextual details', (
    tester,
  ) async {
    _setViewport(tester, const Size(1440, 900));
    await tester.pumpWidget(
      const EasyApp(openStore: openPreferenceWorkspaceStore),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Navigate'), findsNothing);

    await tester.tap(find.widgetWithText(InkWell, 'Calendar').first);
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);
    expect(find.byKey(const ValueKey('calendar-date')), findsOneWidget);
    expect(find.text('Week'), findsNothing);

    await tester.tap(find.widgetWithText(InkWell, 'Tasks').first);
    await tester.pumpAndSettle();
    expect(find.byType(TasksPage), findsOneWidget);
    await tester.tap(find.text('Send the project outline'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close details'), findsOneWidget);

    await tester.tap(find.widgetWithText(InkWell, 'Notes').first);
    await tester.pumpAndSettle();
    expect(find.byType(NotesPage), findsOneWidget);
    expect(find.byTooltip('Close details'), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
  });
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _openMobileDestination(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('Navigate'));
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(
      of: find.byType(OrbitNavigation),
      matching: find.text(label),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pickMode(WidgetTester tester, String mode) async {
  await tester.tap(find.text('Mode'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(MenuItemButton, mode));
  await tester.pumpAndSettle();
}

Future<void> _submitCapture(
  WidgetTester tester,
  String text,
  String tooltip,
) async {
  final input = find.descendant(
    of: find.byType(QuickCapture),
    matching: find.byType(TextFormField),
  );
  await tester.enterText(input, text);
  await tester.pump();
  await tester.tap(find.byTooltip(tooltip));
  await tester.pumpAndSettle();
}
