import 'dart:async';

import 'package:easy/calendar_sources/ics_calendar.dart';
import 'package:easy/calendar_sources/internal_workspace_feed.dart';
import 'package:easy/main.dart';
import 'package:easy/quick_capture.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _key = 'easy.test.durable-capture';
final _capture = find.byType(QuickCapture);
final _input = find.descendant(
  of: _capture,
  matching: find.byType(EditableText),
);

void main() {
  testWidgets(
    'an independent capture appends after another window changes the workspace',
    (tester) async {
      final (:store, preferences: _) = await _open(tester);
      final other = await openPreferenceWorkspaceStore(
        preferences: SharedPreferencesAsync(),
        key: _key,
        readLegacy: () async => throw StateError('Workspace already exists.'),
      );
      final baseline = await other.read();
      await _begin(tester, 'Second window task');
      final first = await other.save(
        WorkspaceMutation.addRecord(WorkspaceRecordCollection.tasks, {
          'id': 'first',
          'title': 'First window task',
          'category': 'work',
          'done': false,
        }),
        expectedRevision: baseline.revision,
      );
      await tester.tap(find.byTooltip('Add task').hitTestable());
      await tester.pumpAndSettle();
      expect(_capture, findsNothing);
      final committed = await store.read();
      expect(committed.revision, first.revision + 1);
      final tasks = WorkspaceData.decode(committed.snapshot.workspaceJson)
          .tasks;
      expect(tasks.map((task) => task.title), [
        'First window task',
        'Second window task',
      ]);
      expect(find.text('First window task').hitTestable(), findsOneWidget);
      expect(find.text('Second window task').hitTestable(), findsOneWidget);
      await other.close();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a rejected capture stays open with the original text and can be retried',
    (tester) async {
      final (:store, :preferences) = await _open(tester);
      final before = await store.read();
      const text = '  Follow up with the studio  ';
      await _begin(tester, text);
      final pending = Completer<void>();
      preferences.holdNext = pending;
      await tester.tap(find.byTooltip('Add task').hitTestable());
      await tester.pump();
      await tester.enterText(_input, 'This edit is too late');
      expect(tester.widget<EditableText>(_input).controller.text, text);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(_capture, findsOneWidget);

      pending.completeError(StateError('Synthetic capture failure'));
      await tester.pumpAndSettle();
      expect(
        find.text('The capture could not be saved. Your text is still here.'),
        findsOneWidget,
      );
      expect(tester.widget<EditableText>(_input).controller.text, text);
      expect(
        (await store.read()).snapshot.workspaceJson,
        before.snapshot.workspaceJson,
      );

      await tester.tap(
        find
            .descendant(of: _capture, matching: find.byTooltip('Close'))
            .hitTestable(),
      );
      await tester.pumpAndSettle();
      expect(find.text('Discard this capture?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(_input).controller.text, text);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Keep editing'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(_capture, findsOneWidget);

      await tester.tap(find.byTooltip('Retry saving capture').hitTestable());
      await tester.pumpAndSettle();
      expect(_capture, findsNothing);
      final after = await store.read();
      expect(after.revision, before.revision + 1);
      expect(
        WorkspaceData.decode(after.snapshot.workspaceJson).tasks.single.title,
        text.trim(),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a typed series reviews its zone and category and retries one atomic insert',
    (tester) async {
      final (:store, :preferences) = await _open(
        tester,
        destination: 'Calendar',
      );
      final before = await store.read();
      const text = 'every Tuesday 19:00 Boxing @UTC /Work';
      await _begin(tester, text);
      expect(find.textContaining('Every Tuesday'), findsOneWidget);
      expect(find.textContaining(' · UTC'), findsOneWidget);
      expect(find.text('Boxing'), findsOneWidget);
      expect((await store.read()).revision, before.revision);

      final other = await openPreferenceWorkspaceStore(
        preferences: SharedPreferencesAsync(),
        key: _key,
        readLegacy: () async => throw StateError('Workspace already exists.'),
      );
      await other.save(
        WorkspaceMutation.addRecord(WorkspaceRecordCollection.tasks, {
          'id': 'concurrent',
          'title': 'Independent task',
          'category': 'personal',
          'done': false,
        }),
      );
      preferences.loseNextReceipt = true;
      await tester.tap(find.byTooltip('Add repeating event').hitTestable());
      await tester.pumpAndSettle();
      expect(_capture, findsOneWidget);
      expect(tester.widget<EditableText>(_input).controller.text, text);
      final first = await other.read();
      expect(first.revision, before.revision + 2);
      final workspace = WorkspaceData.decode(first.snapshot.workspaceJson);
      final anchor = workspace.events.single;
      final master = readInternalSeries(
        workspace.sections[workspaceCalendarSeriesSection],
      ).single;
      expect(workspace.tasks.single.id, 'concurrent');
      expect(master.id, anchor.id);
      expect(master.event.title, 'Boxing');
      expect(anchor.category, 'work');
      expect(master.event.category, 'work');
      expect(master.rule.weekdays, [DateTime.tuesday]);
      expect(master.event.start.kind, IcsDateTimeKind.utc);
      expect(master.event.start.components.hour, 19);
      expect(master.event.end.components.hour, 20);
      expect(anchor.start.toUtc(), master.event.start.components);

      await tester.tap(find.byTooltip('Retry saving capture').hitTestable());
      await tester.pumpAndSettle();
      expect(_capture, findsNothing);
      expect((await other.read()).revision, first.revision);
      expect(
        (await other.read()).snapshot.workspaceJson,
        first.snapshot.workspaceJson,
      );
      await other.close();
      expect(tester.takeException(), isNull);
    },
  );
}

Future<({WorkspaceStore store, _GatedPreferences preferences})> _open(
  WidgetTester tester, {
  String destination = 'Tasks',
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final preferences = _GatedPreferences();
  final previous = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance = preferences;
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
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
              gymSessionJson: [],
              workoutPlanJson: [],
            ),
          ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(
    find
        .byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.label == destination,
        )
        .hitTestable(),
  );
  await tester.pumpAndSettle();
  return (store: store, preferences: preferences);
}

Future<void> _begin(WidgetTester tester, String text) async {
  await tester.tap(find.text('New').hitTestable());
  await tester.pumpAndSettle();
  await tester.enterText(_input, text);
  await tester.pumpAndSettle();
}

final class _GatedPreferences extends InMemorySharedPreferencesAsync {
  _GatedPreferences() : super.empty();

  Completer<void>? holdNext;
  bool loseNextReceipt = false;

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async {
    if (holdNext case final pending? when key == _key) {
      holdNext = null;
      await pending.future;
    }
    final saved = await super.setString(key, value, options);
    if (loseNextReceipt && key == _key) {
      loseNextReceipt = false;
      throw StateError('Synthetic missed save receipt');
    }
    return saved;
  }
}
