import 'dart:convert';

import 'package:easy/focus/focus_mode.dart';
import 'package:easy/main.dart';
import 'package:easy/settings_page.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

const _storageKey = 'easy.test.focus-mode-save';
const _draft = 'Studio view';
const _calendar = 'calendarPreferences';
const _work = {'accountId': 'easy-local', 'calendarId': 'work'};
const _study = {'accountId': 'easy-local', 'calendarId': 'study'};
const _personal = {'accountId': 'easy-local', 'calendarId': 'personal'};

void main() {
  testWidgets('focus save retries around unrelated records and memberships', (
    tester,
  ) async {
    final (store, preferences) = await _openModes(tester);
    await _press(tester, 'Work');
    await tester.enterText(find.byType(TextFormField), _draft);
    await tester.tap(find.byTooltip('Red'));
    await tester.pumpAndSettle();

    final before = await store.read();
    final latest = _document(before);
    _mode(latest, 'study')['name'] = 'Reading desk';
    _mode(latest, 'work')['futureModeField'] = 'keep';
    (_mode(latest, 'work')['sections'] as List).add('futurePanel');
    final latestCalendar = latest[_calendar] as Map<String, Object?>;
    latestCalendar['memberships'] = {
      'work': [_work],
      'study': [_study, _personal],
    };
    (latest['tasks'] as List).single['futureRecordField'] = {'keep': true};
    final newer = await store.save(
      WorkspaceMutation.workspace(jsonEncode(latest)),
      expectedRevision: before.revision,
    );
    preferences.rejectNextWrite = true;

    await _press(tester, 'Save mode');
    expect(find.text('Edit focus mode'), findsOneWidget);
    expect(find.text(_draft), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'The mode could not be saved. Your changes are still here.',
      ),
      findsOneWidget,
    );
    final failed = await store.read();
    expect(failed.revision, newer.revision);
    expect(failed.snapshot.workspaceJson, newer.snapshot.workspaceJson);

    await _press(tester, 'Retry save');
    expect(find.text('Edit focus mode'), findsNothing);
    expect(find.text(_draft), findsOneWidget);
    expect(find.text('Reading desk'), findsOneWidget);
    final saved = await store.read();
    expect(saved.revision, newer.revision + 1);
    final document = _document(saved);
    expect(_mode(document, 'work'), {
      ..._mode(latest, 'work'),
      'name': _draft,
      'color': 0xffb24f43,
    });
    expect(document[_calendar], latestCalendar);
    expect(document['tasks'], latest['tasks']);

    await _press(tester, _draft);
    await _press(tester, 'Delete mode');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete mode'));
    await tester.pumpAndSettle();
    final deleted = await store.read();
    expect(deleted.revision, saved.revision + 1);
    expect(find.text(_draft), findsNothing);
    expect(_document(deleted)[_calendar], {
      ...latestCalendar,
      'memberships': {
        'study': [_study, _personal],
      },
    });

    await _press(tester, 'New mode');
    await tester.enterText(find.byType(TextFormField), 'Reading and planning');
    await _press(tester, 'All categories');
    await tester.tap(find.widgetWithText(FilterChip, 'Study'));
    await tester.pumpAndSettle();
    await _press(tester, 'Save mode');
    final created = await store.read();
    expect(created.revision, deleted.revision + 1);
    final createdDocument = _document(created);
    final createdMode = (createdDocument['focusProfiles'] as List).singleWhere(
      (value) => value['name'] == 'Reading and planning',
    );
    expect(createdDocument[_calendar], {
      ...latestCalendar,
      'memberships': {
        'study': [_study, _personal],
        createdMode['id']: [_study],
      },
    });
    expect(createdDocument['tasks'], latest['tasks']);
  });

  testWidgets('a competing edit of the same focus mode retains the draft', (
    tester,
  ) async {
    final (store, _) = await _openModes(tester);
    await _press(tester, 'Work');
    await tester.enterText(find.byType(TextFormField), _draft);
    final before = await store.read();
    final latest = _document(before);
    _mode(latest, 'work')['name'] = 'Reviewed workspace';
    final newer = await store.save(
      WorkspaceMutation.workspace(jsonEncode(latest)),
      expectedRevision: before.revision,
    );

    await _press(tester, 'Save mode');
    expect(find.text(_draft), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'This focus mode changed since you opened it. Your changes are still here.',
      ),
      findsOneWidget,
    );
    await _press(tester, 'Retry save');
    final conflict = await store.read();
    expect(conflict.revision, newer.revision);
    expect(conflict.snapshot.workspaceJson, newer.snapshot.workspaceJson);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await _press(tester, 'Discard');
    expect(find.text('Reviewed workspace'), findsOneWidget);
    expect(find.text(_draft), findsNothing);
  });
}

Future<(WorkspaceStore, _FailingPreferences)> _openModes(
  WidgetTester tester,
) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final previous = SharedPreferencesAsyncPlatform.instance;
  final preferences = _FailingPreferences();
  SharedPreferencesAsyncPlatform.instance = preferences;
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  final fixture = {
    'workspaceSetup': 'complete',
    'tasks': [
      {'id': 'task', 'title': 'Catch up', 'category': 'work', 'done': false},
    ],
    'events': [],
    'notes': [],
    'focusProfiles': standardFocusModes().map((mode) => mode.toJson()).toList(),
    _calendar: {
      'allCalendars': [_work, _study],
      'memberships': {
        'work': [_work],
        'study': [_study],
      },
      'defaultWriteCalendar': _work,
      'futureCalendarField': true,
    },
  };
  late WorkspaceStore store;
  await tester.pumpWidget(
    EasyApp(
      openStore: ({required preferences, required readLegacy}) async =>
          store = await openPreferenceWorkspaceStore(
            key: _storageKey,
            preferences: preferences,
            readLegacy: () async => WorkspaceSnapshot(
              workspaceJson: jsonEncode(fixture),
              gymSessionJson: const [],
              workoutPlanJson: const [],
            ),
          ),
    ),
  );
  await tester.pumpAndSettle();
  await _press(tester, 'Settings');
  await tester.tap(
    find.descendant(
      of: find.byType(SettingsPage),
      matching: find.text('Focus modes'),
    ),
  );
  await tester.pumpAndSettle();
  return (store, preferences);
}

Future<void> _press(WidgetTester tester, String text) async {
  final finder = find.text(text).first;
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Map<String, Object?> _document(WorkspaceRevision revision) =>
    jsonDecode(revision.snapshot.workspaceJson) as Map<String, Object?>;

Map<String, Object?> _mode(Map<String, Object?> data, String id) =>
    (data['focusProfiles'] as List).cast<Map<String, Object?>>().singleWhere(
      (value) => value['id'] == id,
    );

final class _FailingPreferences extends InMemorySharedPreferencesAsync {
  _FailingPreferences() : super.empty();

  bool rejectNextWrite = false;

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async {
    if (key == _storageKey && rejectNextWrite) {
      rejectNextWrite = false;
      throw StateError('Synthetic mode workspace write failure');
    }
    return super.setString(key, value, options);
  }
}
