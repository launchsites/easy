import 'package:easy/calendar_page.dart';
import 'package:easy/main.dart';
import 'package:easy/scheduling/availability_settings.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/task_model.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  for (final (viewport, occupied) in [
    (const Size(390, 844), false),
    (const Size(1440, 900), false),
    (const Size(390, 844), true),
  ]) {
    testWidgets('Today flags only a verified free gap at $viewport $occupied', (
      tester,
    ) async {
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = viewport;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final now = DateTime.now();
      final day = dateOnly(now);
      final hasTime =
          !occupied &&
          plusDays(day, 1).difference(now) >
              const Duration(minutes: 1, seconds: 4);
      const taskId = 'small-work';
      const title = 'Send the studio notes';
      final data = WorkspaceData(
        tasks: [
          TaskItem(
            id: taskId,
            title: title,
            category: 'work',
            date: day,
            estimatedMinutes: 1,
          ),
        ],
        events: [
          if (occupied)
            CalendarEvent(
              id: 'fixed',
              title: 'Booked appointment',
              start: now.subtract(const Duration(minutes: 1)),
              end: now.add(const Duration(minutes: 15)),
              category: 'work',
            ),
        ],
        notes: [],
        sections: {
          'schedulingSettings': SchedulingSettings(
            availability: [
              WeeklyAvailability(
                id: 'work-hours',
                weekdays: [day.weekday],
                startMinute: 0,
                endMinute: 1440,
                categories: ['work'],
              ),
            ],
          ).toJson(),
        },
      );
      final prefs = SharedPreferencesAsync();
      await prefs.setString('easy.workspace.v1', data.encode());
      await tester.pumpWidget(
        const EasyApp(openStore: openPreferenceWorkspaceStore),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.text('Fits now'), hasTime ? findsOneWidget : findsNothing);
      final store = await openPreferenceWorkspaceStore(
        preferences: prefs,
        readLegacy: () async =>
            throw StateError('Expected the seeded workspace'),
      );
      final before = await store.read();
      expect(before.revision, 1);
      expect(
        WorkspaceData.decode(before.snapshot.workspaceJson).tasks.single.done,
        isFalse,
      );

      if (hasTime) {
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mark done'));
        await tester.pumpAndSettle();
        expect(find.text('Fits now'), findsNothing);
        expect(
          WorkspaceData.decode((await store.read()).snapshot.workspaceJson)
              .tasks
              .single
              .done,
          isTrue,
        );
      }
      await store.close();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  }

  for (final resume in [false, true]) {
    testWidgets(
      'Today withdraws a fit after ${resume ? 'resuming' : 'returning'} to a newer saved workspace',
      (tester) async {
        final previous = SharedPreferencesAsyncPlatform.instance;
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1440, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final now = DateTime.now();
        final day = dateOnly(now);
        if (plusDays(day, 1).difference(now) <=
            const Duration(minutes: 1, seconds: 4)) {
          markTestSkipped('The fixture needs an open minute before midnight.');
          return;
        }
        final workspace = WorkspaceData(
          events: [],
          tasks: [
            TaskItem(
              id: 'follow-up',
              title: 'Send follow-up',
              category: 'work',
              date: day,
              estimatedMinutes: 1,
            ),
          ],
          notes: [],
          sections: {
            'schedulingSettings': SchedulingSettings(
              availability: [
                WeeklyAvailability(
                  id: 'working-time',
                  weekdays: [day.weekday],
                  startMinute: 0,
                  endMinute: 1440,
                  categories: ['work'],
                ),
              ],
            ).toJson(),
          },
        );
        final preferences = SharedPreferencesAsync();
        await preferences.setString('easy.workspace.v1', workspace.encode());
        await tester.pumpWidget(
          const EasyApp(openStore: openPreferenceWorkspaceStore),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(find.text('Fits now'), findsOneWidget);

        if (resume) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
        } else {
          await tester.tap(find.bySemanticsLabel('Tasks').hitTestable().first);
        }
        await tester.pumpAndSettle();

        final otherWindow = await openPreferenceWorkspaceStore(
          preferences: preferences,
          readLegacy: () async =>
              throw StateError('Expected the saved fixture'),
        );
        final before = await otherWindow.read();
        final booked = workspace.copyWith(
          events: [
            CalendarEvent(
              id: 'call',
              title: 'Newly booked call',
              start: now.subtract(const Duration(minutes: 1)),
              end: now.add(const Duration(minutes: 15)),
              category: 'work',
            ),
          ],
        );
        final latest = await otherWindow.save(
          WorkspaceMutation.workspace(booked.encode()),
          expectedRevision: before.revision,
        );

        if (resume) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        } else {
          await tester.tap(find.bySemanticsLabel('Today').hitTestable().first);
        }
        await tester.pump();
        expect(find.text('Fits now'), findsNothing);
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pumpAndSettle();
        expect(find.text('Send follow-up'), findsOneWidget);
        expect(find.text('Fits now'), findsNothing);
        expect((await otherWindow.read()).revision, latest.revision);
        await otherWindow.close();
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      },
    );
  }
}
