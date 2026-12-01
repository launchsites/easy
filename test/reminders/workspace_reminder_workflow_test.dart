import 'package:easy/calendar_page.dart';
import 'package:easy/main.dart';
import 'package:easy/reminders/local_reminder.dart';
import 'package:easy/reminders/local_reminder_backend.dart';
import 'package:easy/reminders/workspace_record_reminders.dart';
import 'package:easy/search/workspace_search_dialog.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/task_model.dart';
import 'package:easy/today_page.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import 'local_reminder_test.dart' show MemoryReminderBackend;

void main() {
  testWidgets(
    'a relative event alert follows a saved event move and can be removed',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      FlutterSecureStorage.setMockInitialValues({});
      final now = DateTime.now();
      final start = dateOnly(plusDays(now, 1)).add(const Duration(hours: 14));
      const title = 'Private appointment';
      final stored = WorkspaceData(
        events: [
          CalendarEvent(
            id: 'appt',
            title: title,
            category: 'personal',
            start: start,
            end: start.add(const Duration(hours: 1)),
          ),
        ],
        tasks: [],
        notes: [],
      );
      final backend = MemoryReminderBackend()
        ..capabilities = const LocalReminderCapabilities(
          permission: LocalReminderPermission.notDetermined,
          exactScheduling: true,
        );
      await tester.pumpWidget(
        EasyApp(
          reminderBackend: backend,
          openStore: ({required preferences, required readLegacy}) =>
              openPreferenceWorkspaceStore(
                preferences: preferences,
                readLegacy: () async => WorkspaceSnapshot(
                  workspaceJson: stored.encode(),
                  gymSessionJson: const [],
                  workoutPlanJson: const [],
                ),
              ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Search workspace'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), title);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(WorkspaceSearchDialog),
          matching: find.widgetWithText(InkWell, title),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set reminder'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Before the start'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '25');
      await tester.tap(find.text('Save reminder'));
      await tester.pumpAndSettle();
      expect(find.text('Edit reminder'), findsOneWidget);
      expect(backend.permissionPrompts, 0);
      expect(backend.requests, isEmpty);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Reminders'));
      await tester.tap(find.text('Reminders'));
      await tester.pumpAndSettle();
      expect(backend.permissionPrompts, 0);
      await tester.tap(find.text('Allow notifications'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deliver reminders'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(backend.requests.values.single.title, 'Easy');
      expect(
        backend.requests.values.single.at,
        start.subtract(const Duration(minutes: 25)).toUtc(),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      final originalAlert = backend.requests.values.single;
      await tester.tap(find.text('Edit').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Change start time'));
      await tester.pumpAndSettle();
      final picker = tester.element(find.byType(TimePickerDialog));
      Navigator.pop(picker, const TimeOfDay(hour: 16, minute: 15));
      await tester.pumpAndSettle();
      expect(backend.requests.values.single, originalAlert);
      await tester.tap(find.text('Save changes').hitTestable());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(backend.requests.keys, [originalAlert.id]);
      expect(
        backend.requests.values.single.at,
        DateTime(start.year, start.month, start.day, 15, 50).toUtc(),
      );
      await tester.tap(find.text('Edit reminder'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove reminder'));
      await tester.pumpAndSettle();
      expect(backend.requests, isEmpty);
      expect(backend.permissionPrompts, 1);
    },
  );

  testWidgets(
    'only saved completion and planning changes reconcile local alerts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final previous = SharedPreferencesAsyncPlatform.instance;
      final preferences = _FailingPreferences();
      SharedPreferencesAsyncPlatform.instance = preferences;
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      FlutterSecureStorage.setMockInitialValues({});
      const settings = LocalReminderSettingsStore();
      await settings.save(const LocalReminderSettings(enabled: true));

      final now = DateTime.now();
      final start = now.add(const Duration(hours: 6));
      final task = TaskItem(
        id: 'task',
        title: 'Send studio review',
        category: 'work',
        date: dateOnly(now),
      );
      CalendarEvent event(String id, {String? plannedTaskId}) => CalendarEvent(
        id: id,
        title: 'Calendar entry $id',
        category: 'work',
        start: start,
        end: start.add(const Duration(hours: 1)),
        plannedTaskId: plannedTaskId,
      );
      final meeting = event('meeting');
      final block = event('block', plannedTaskId: task.id);
      final taskTarget = ReminderTarget(
        kind: ReminderTargetKind.task,
        recordId: task.id,
      );
      final blockTarget = targetForLocalCalendarEvent(block);
      final meetingTarget = targetForLocalCalendarEvent(meeting);
      final stored = WorkspaceData(
        tasks: [task],
        notes: [],
        events: [meeting, block],
        sections: {
          recordRemindersSection: [
            RecordReminderPreference.absolute(
              target: taskTarget,
              at: now.add(const Duration(hours: 2)),
            ).toJson(),
            for (final target in [meetingTarget, blockTarget])
              RecordReminderPreference.relative(
                target: target,
                minutesBeforeStart: 25,
              ).toJson(),
          ],
        },
      );
      final backend = MemoryReminderBackend();
      await tester.pumpWidget(
        EasyApp(
          reminderBackend: backend,
          reminderSettings: settings,
          openStore: ({required preferences, required readLegacy}) =>
              openPreferenceWorkspaceStore(
                key: _reminderWorkflowStorageKey,
                preferences: preferences,
                readLegacy: () async => WorkspaceSnapshot(
                  workspaceJson: stored.encode(),
                  gymSessionJson: const [],
                  workoutPlanJson: const [],
                ),
              ),
        ),
      );
      await _settleReminders(tester);
      final original = Map.of(backend.requests);
      expect(original, hasLength(3));
      final checkbox = find.descendant(
        of: find.byType(TodayPage),
        matching: find.byType(Checkbox),
      );

      preferences.rejectWrite = true;
      await tester.tap(checkbox);
      await _settleReminders(tester);
      expect(preferences.rejectWrite, isFalse);
      expect(tester.widget<Checkbox>(checkbox).value, isFalse);
      expect(backend.requests, original);

      await tester.tap(checkbox);
      await _settleReminders(tester);
      expect(tester.widget<Checkbox>(checkbox).value, isTrue);
      expect(backend.requests.keys, [meetingTarget.notificationId]);

      await tester.tap(checkbox);
      await _settleReminders(tester);
      expect(tester.widget<Checkbox>(checkbox).value, isFalse);
      expect(backend.requests, original);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Features'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Day planning'));
      await _settleReminders(tester);
      expect(
        backend.requests,
        {...original}..remove(blockTarget.notificationId),
      );
      await tester.tap(find.text('Day planning'));
      await _settleReminders(tester);
      expect(backend.requests, original);
      expect(backend.permissionPrompts, 0);
      expect(backend.exactPrompts, 0);
    },
  );

  for (final disabledDelivery in [false, true]) {
    testWidgets(
      disabledDelivery
          ? 'resume honors delivery disabled by another open workspace'
          : 'resume honors completion saved by another open workspace',
      (tester) async {
        final previous = SharedPreferencesAsyncPlatform.instance;
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
        FlutterSecureStorage.setMockInitialValues({});
        const settings = LocalReminderSettingsStore();
        await settings.save(const LocalReminderSettings(enabled: true));
        final backend = MemoryReminderBackend();
        final now = DateTime.now();
        const task = TaskItem(
          id: 'external-edit',
          title: 'Complete the review',
          category: 'work',
        );
        final target = ReminderTarget(
          kind: ReminderTargetKind.task,
          recordId: task.id,
        );
        final workspace = WorkspaceData(
          tasks: [task],
          notes: [],
          events: [],
          sections: {
            recordRemindersSection: [
              RecordReminderPreference.absolute(
                target: target,
                at: now.add(const Duration(hours: 2)),
              ).toJson(),
            ],
          },
        );
        late WorkspaceStore store;
        await tester.pumpWidget(
          EasyApp(
            reminderBackend: backend,
            reminderSettings: settings,
            openStore: ({required preferences, required readLegacy}) async =>
                store = await openPreferenceWorkspaceStore(
                  preferences: preferences,
                  readLegacy: () async => WorkspaceSnapshot(
                    workspaceJson: workspace.encode(),
                    gymSessionJson: const [],
                    workoutPlanJson: const [],
                  ),
                ),
          ),
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await _settleReminders(tester);
        expect(backend.requests.keys, [target.notificationId]);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await _settleReminders(tester);
        if (disabledDelivery) {
          await settings.save(const LocalReminderSettings());
        } else {
          final head = await store.read();
          final updated = workspace.copyWith(
            tasks: [task.withDone(true, completedAt: now.toUtc())],
          );
          await store.save(
            WorkspaceMutation.workspace(updated.encode()),
            expectedRevision: head.revision,
          );
        }
        await backend.cancel([target.notificationId]);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await _settleReminders(tester);
        expect(backend.requests, isEmpty);
      },
    );
  }
}

Future<void> _settleReminders(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 150));
  await tester.pumpAndSettle();
}

const _reminderWorkflowStorageKey = 'easy.test.reminder-workflow';

final class _FailingPreferences extends InMemorySharedPreferencesAsync {
  _FailingPreferences() : super.empty();

  bool rejectWrite = false;

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async {
    if (rejectWrite && key == _reminderWorkflowStorageKey) {
      rejectWrite = false;
      throw StateError('Synthetic workspace write failure');
    }
    return super.setString(key, value, options);
  }
}
