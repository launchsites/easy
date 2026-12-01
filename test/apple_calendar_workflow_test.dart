import 'dart:convert';

import 'package:easy/calendar_page.dart';
import 'package:easy/calendar_sources/event_kit_calendar_adapter.dart';
import 'package:easy/main.dart';
import 'package:easy/notes/note_model.dart';
import 'package:easy/settings_page.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('a local event is copied exactly once only after Apple review', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);

    const bridge = MethodChannel('easy/event_kit_calendar');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    const target = {
      'accountId': 'fake-account',
      'calendarId': 'fake-calendar',
      'name': 'Personal calendar',
      'accountName': 'Test account',
      'canWrite': true,
    };
    messenger.setMockMethodCallHandler(bridge, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'accessStatus':
          return 'full';
        case 'calendars':
          return [target];
        case 'prepareCreate':
          final arguments = call.arguments as Map;
          final draft = arguments['draft'] as Map;
          expect(draft['title'], 'Studio review');
          return {
            ...target,
            'reviewToken': 'checked-on-device',
            'startMilliseconds': draft['startMilliseconds'],
            'endMilliseconds': draft['endMilliseconds'],
            'timeZoneId': 'Europe/London',
          };
        case 'createReviewedEvent':
          expect(call.arguments, {
            'reviewToken': 'checked-on-device',
            'confirmed': true,
          });
          return {...target, 'eventId': 'created-once'};
        default:
          fail('Unexpected method ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
    const app = EasyApp(
      openStore: openPreferenceWorkspaceStore,
      calendarAdapter: EventKitCalendarAdapter(platform: TargetPlatform.iOS),
    );

    Future<void> showCopyReview() async {
      await tester.tap(find.text('Copy to Apple Calendar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal calendar'));
      await tester.pumpAndSettle();
      expect(find.text('Copy to Apple Calendar?'), findsOneWidget);
      expect(find.text('Personal calendar · Test account'), findsOneWidget);
      expect(find.text('Europe/London'), findsOneWidget);
    }

    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('Studio review'));
    await tester.pumpAndSettle();
    await showCopyReview();
    expect(calls.where((method) => method == 'createReviewedEvent'), isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls.where((method) => method == 'createReviewedEvent'), isEmpty);
    await showCopyReview();
    await tester.tap(find.text('Add to calendar'));
    await tester.pumpAndSettle();
    expect(
      calls.where((method) => method == 'createReviewedEvent'),
      hasLength(1),
    );
    expect(calls, isNot(contains('requestReadAccess')));
    expect(find.text('Copy to Apple Calendar'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Studio review'));
    await tester.pumpAndSettle();
    expect(find.text('Copy to Apple Calendar'), findsNothing);
  });

  for (final (peer, viewport, focusRefresh) in [
    for (final value in _PeerCalendarLink.values)
      (value, const Size(1440, 900), false),
    (_PeerCalendarLink.unrelated, const Size(390, 844), false),
    (_PeerCalendarLink.unrelated, const Size(1440, 900), true),
    (_PeerCalendarLink.conflicting, const Size(1440, 900), true),
  ]) {
    final name = focusRefresh
        ? 'Apple receipt remains recoverable across a Focus save with ${peer.name} head'
        : 'Apple copy checks ${peer.name} head at $viewport';
    testWidgets(name, (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = viewport;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final previous = SharedPreferencesAsyncPlatform.instance;
      final platform = _AppleLinkPreferences();
      SharedPreferencesAsyncPlatform.instance = platform;
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);

      const title = 'Calendar handoff';
      const eventId = 'handoff';
      const copiesKey = 'appleCalendarCopies';
      const apple = {
        'accountId': 'fake-account',
        'calendarId': 'fake-calendar',
      };
      const work = {'accountId': 'easy-local', 'calendarId': 'work'};
      const calendarPreferences = {
        'allCalendars': [work],
        'memberships': {
          'work': [work, apple],
          'study': [apple],
        },
        'defaultWriteCalendar': apple,
        'futureCalendarField': true,
      };
      final now = DateTime.now();
      final workspace = WorkspaceData(
        events: [
          CalendarEvent(
            id: eventId,
            title: title,
            category: 'work',
            start: now.subtract(const Duration(minutes: 1)),
            end: now.add(const Duration(hours: 1)),
          ),
        ],
        tasks: [],
        notes: [],
        sections: {
          if (focusRefresh) 'calendarPreferences': calendarPreferences,
        },
      );
      final preferences = SharedPreferencesAsync();
      await preferences.setString('easy.workspace.v1', workspace.encode());

      const bridge = MethodChannel('easy/event_kit_calendar');
      final messenger = tester.binding.defaultBinaryMessenger;
      const source = {
        'accountId': 'fake-account',
        'calendarId': 'fake-calendar',
        'name': 'Test calendar',
        'accountName': 'No real account',
        'canWrite': true,
      };
      const receipt = {
        'accountId': 'fake-account',
        'calendarId': 'fake-calendar',
        'eventId': 'one-created-copy',
      };
      final stoppingBeforeCreate =
          peer == _PeerCalendarLink.movedSource ||
          peer == _PeerCalendarLink.alreadyLinked;
      final storageFailure =
          focusRefresh && peer == _PeerCalendarLink.unrelated;
      final rejectsReceipt =
          peer == _PeerCalendarLink.conflicting ||
          peer == _PeerCalendarLink.movedDuringCreate ||
          peer == _PeerCalendarLink.deletedDuringCreate;
      final peerLink = switch (peer) {
        _PeerCalendarLink.unrelated ||
        _PeerCalendarLink.movedSource ||
        _PeerCalendarLink.movedDuringCreate ||
        _PeerCalendarLink.deletedDuringCreate => null,
        _PeerCalendarLink.sameReceipt => receipt,
        _PeerCalendarLink.conflicting || _PeerCalendarLink.alreadyLinked => {
          ...receipt,
          'eventId': 'different-apple-copy',
        },
      };
      var creates = 0;
      Future<void> Function()? saveDuringCreate;
      messenger.setMockMethodCallHandler(bridge, (call) async {
        switch (call.method) {
          case 'accessStatus':
            return 'full';
          case 'calendars':
            return [source];
          case 'events':
            return [];
          case 'prepareCreate':
            final draft = (call.arguments as Map)['draft'] as Map;
            expect(draft['title'], title);
            return {
              ...source,
              'reviewToken': 'synthetic-reviewed-token',
              'startMilliseconds': draft['startMilliseconds'],
              'endMilliseconds': draft['endMilliseconds'],
              'timeZoneId': 'Europe/London',
            };
          case 'createReviewedEvent':
            expect(call.arguments, {
              'reviewToken': 'synthetic-reviewed-token',
              'confirmed': true,
            });
            creates++;
            await saveDuringCreate?.call();
            if (storageFailure) platform.rejectNextWrite = true;
            return {...source, ...receipt};
          default:
            fail('Unexpected mock method ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
      await tester.pumpWidget(
        const EasyApp(
          openStore: openPreferenceWorkspaceStore,
          calendarAdapter: EventKitCalendarAdapter(
            platform: TargetPlatform.iOS,
          ),
        ),
      );
      final mobile = viewport.width < 720;
      Future<void> openEvent() async {
        await tester.ensureVisible(find.text(title).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text(title).hitTestable());
        await tester.pumpAndSettle();
      }

      await tester.pumpAndSettle();
      await openEvent();
      await tester.ensureVisible(find.text('Copy to Apple Calendar'));
      await tester.tap(find.text('Copy to Apple Calendar').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test calendar'));
      await tester.pumpAndSettle();
      expect(find.text('Copy to Apple Calendar?'), findsOneWidget);
      expect(creates, 0);

      final other = await openPreferenceWorkspaceStore(
        preferences: preferences,
        readLegacy: () async => throw StateError('Expected the saved fixture'),
      );
      final initial = await other.read();
      final note = NoteItem(
        id: 'peer-note',
        title: 'Saved outside this window',
        body: 'Unrelated to the calendar',
        updated: now,
      );
      final remote = workspace
          .copyWith(
            notes: [note],
            events: [
              if (peer == _PeerCalendarLink.movedSource ||
                  peer == _PeerCalendarLink.movedDuringCreate)
                CalendarEvent(
                  id: eventId,
                  title: 'Updated appointment',
                  category: 'work',
                  start: now.add(const Duration(hours: 2)),
                  end: now.add(const Duration(hours: 3)),
                )
              else if (peer != _PeerCalendarLink.deletedDuringCreate)
                workspace.events.single,
            ],
          )
          .withSection(
            copiesKey,
            peerLink == null ? null : {eventId: peerLink},
          );
      late WorkspaceRevision peerHead;
      final remoteDocument =
          jsonDecode(remote.encode()) as Map<String, Object?>;
      if (peer == _PeerCalendarLink.unrelated && !focusRefresh) {
        (remoteDocument['notes'] as List).single['futureNoteField'] = {'x': 1};
      }
      Future<void> savePeer() async {
        peerHead = await other.save(
          WorkspaceMutation.workspace(jsonEncode(remoteDocument)),
          expectedRevision: initial.revision,
        );
      }

      if (peer == _PeerCalendarLink.sameReceipt || rejectsReceipt) {
        saveDuringCreate = savePeer;
      } else if (!storageFailure) {
        await savePeer();
      }

      await tester.tap(find.text('Add to calendar'));
      await tester.pumpAndSettle();
      if (stoppingBeforeCreate) {
        expect(creates, 0);
        expect(find.text('Save calendar link'), findsNothing);
        expect(
          find.textContaining('The saved event could not be verified'),
          findsOneWidget,
        );
        final stored = await other.read();
        expect(stored.revision, peerHead.revision);
        expect(stored.snapshot.workspaceJson, peerHead.snapshot.workspaceJson);
        await other.close();
        await tester.pumpWidget(const SizedBox());
        return;
      }
      expect(creates, 1);
      if (mobile) await openEvent();
      if (!focusRefresh && !rejectsReceipt) {
        final saved = await other.read();
        final current = jsonDecode(saved.snapshot.workspaceJson) as Map;
        final added = peer == _PeerCalendarLink.unrelated ? 1 : 0;
        expect(saved.revision, peerHead.revision + added);
        expect(current[copiesKey], {eventId: receipt});
        expect(current['notes'], remoteDocument['notes']);
        expect(find.text('Save calendar link'), findsNothing);
        expect(find.text('Copy to Apple Calendar'), findsNothing);
        await other.close();
        await tester.pumpWidget(const SizedBox());
        return;
      }
      if (storageFailure) {
        expect((await other.read()).revision, initial.revision);
        await savePeer();
      }
      expect(find.text('Save calendar link'), findsOneWidget);
      expect((await other.read()).revision, peerHead.revision);

      var baseline = peerHead;
      if (focusRefresh) {
        await _saveFocusRename(tester);
        baseline = await other.read();
        final merged = jsonDecode(baseline.snapshot.workspaceJson) as Map;
        expect(baseline.revision, peerHead.revision + 1);
        expect(merged['calendarPreferences'], calendarPreferences);
        expect((merged['focusProfiles'] as List).first['name'], 'Studio view');
        expect(merged['notes'], [note.toJson()]);
        await openEvent();
        expect(find.text('Save calendar link'), findsOneWidget);
        expect(find.text('Copy to Apple Calendar'), findsNothing);
      }

      final attempts = rejectsReceipt ? 2 : 1;
      for (var attempt = 0; attempt < attempts; attempt++) {
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Save calendar link'));
        await tester.tap(find.text('Save calendar link').hitTestable());
        await tester.pumpAndSettle();
        final saved = await other.read();
        final current = jsonDecode(saved.snapshot.workspaceJson) as Map;
        expect(current['notes'], [note.toJson()]);
        expect(creates, 1);
        if (mobile) await openEvent();
        expect(find.text('Copy to Apple Calendar'), findsNothing);
        expect(find.text('Edit').hitTestable(), findsOneWidget);
        if (rejectsReceipt) {
          expect(saved.revision, baseline.revision);
          expect(saved.snapshot.workspaceJson, baseline.snapshot.workspaceJson);
          expect(find.text('Save calendar link'), findsOneWidget);
        } else {
          final added = peer == _PeerCalendarLink.unrelated ? 1 : 0;
          expect(saved.revision, baseline.revision + added);
          expect(current[copiesKey], {eventId: receipt});
          expect(find.text('Save calendar link'), findsNothing);
          expect(find.text('Calendar link saved.'), findsOneWidget);
        }
      }
      await other.close();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _saveFocusRename(WidgetTester tester) async {
  Future<void> press(String label) async {
    final target = find.text(label).first;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
  await press('Settings');
  await tester.tap(
    find.descendant(
      of: find.byType(SettingsPage),
      matching: find.text('Focus modes'),
    ),
  );
  await tester.pumpAndSettle();
  await press('Work');
  await tester.enterText(find.byType(TextFormField), 'Studio view');
  await press('Save mode');
  expect(find.text('Edit focus mode'), findsNothing);
  await tester.pageBack();
  await tester.pumpAndSettle();
  await tester.pageBack();
  await tester.pumpAndSettle();
}

enum _PeerCalendarLink {
  unrelated,
  sameReceipt,
  conflicting,
  movedSource,
  alreadyLinked,
  movedDuringCreate,
  deletedDuringCreate,
}

final class _AppleLinkPreferences extends InMemorySharedPreferencesAsync {
  _AppleLinkPreferences() : super.empty();

  bool rejectNextWrite = false;

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) {
    if (key == 'easy.storage.v2' && rejectNextWrite) {
      rejectNextWrite = false;
      return Future.error(StateError('Synthetic link persistence failure'));
    }
    return super.setString(key, value, options);
  }
}
