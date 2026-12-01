import 'package:easy/capture/capture_archive.dart';
import 'package:easy/capture/capture_review_sheet.dart';
import 'package:easy/main.dart';
import 'package:easy/preferences/feature_preferences.dart';
import 'package:easy/storage/attachment_store.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  for (final width in [320.0, 390.0, 1280.0]) {
    testWidgets('workspace opens saved captures at ${width.toInt()} px', (
      tester,
    ) async {
      final previousPrefs = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(
        () => SharedPreferencesAsyncPlatform.instance = previousPrefs,
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final date = DateTime(2026, 12, 1, 9);
      const clause = 'Work: Task: Check the studio keys';
      final raw =
          'After bench press, I stretched.\n$clause\n'
          '${List.filled(50, 'A longer note with exact punctuation — still here.').join('\n')}';
      final voice = CaptureArchiveEntry(
        id: 'applied-voice',
        capturedAt: date,
        applied: true,
        voiceTranscript: true,
        text: raw,
        audio: AttachmentRef(
          id: 'a' * 64,
          format: AttachmentFormat.wav,
          byteLength: 88,
        ),
      );
      final typed = CaptureArchiveEntry(
        id: 'applied-typed',
        capturedAt: date.add(const Duration(minutes: 2)),
        applied: true,
        text: 'An already reviewed typed message',
      );
      final draft = CaptureArchiveEntry(
        id: 'pending-draft',
        capturedAt: date.add(const Duration(minutes: 3)),
        text: 'A pending message',
      );
      final seed = WorkspaceData(
        events: [],
        tasks: [],
        notes: [],
        captures: [voice, typed, draft],
        sections: {
          'features': FeaturePreferences()
              .withValue(EasyFeature.captureMedia, width >= 390)
              .toJson(),
        },
      );
      late WorkspaceStore store;
      await tester.pumpWidget(
        EasyApp(
          openStore: ({required preferences, required readLegacy}) async =>
              store = await openPreferenceWorkspaceStore(
                preferences: preferences,
                readLegacy: () async => WorkspaceSnapshot(
                  workspaceJson: seed.encode(),
                  gymSessionJson: [],
                  workoutPlanJson: [],
                ),
              ),
        ),
      );
      await tester.pumpAndSettle();
      final before = await store.read();

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      if (width < 720) {
        await tap(find.byTooltip('Add item'));
        expect(
          find.text(width >= 390 ? 'Meal photo' : 'Meal log'),
          findsOneWidget,
        );
      } else {
        await tap(find.widgetWithText(TextButton, 'Capture'));
        expect(
          find.widgetWithText(MenuItemButton, 'Meal photo'),
          findsOneWidget,
        );
      }
      await tap(find.text('Capture inbox').hitTestable());
      await tap(find.text('Saved captures'));
      expect(find.text('Saved drafts'), findsOneWidget);
      expect(find.text(draft.text), findsNothing);

      final sheet = find.byType(CaptureReviewSheet);
      final dialog = find.byType(AlertDialog);
      final close = find.descendant(of: dialog, matching: find.text('Close'));
      final playback = find.descendant(
        of: dialog,
        matching: find.text('Play recording'),
      );
      Finder savedText(String value) => find.descendant(
        of: find.byType(SelectionArea),
        matching: find.text(value),
      );
      await tap(find.widgetWithText(ListTile, typed.text));
      expect(savedText(typed.text), findsOneWidget);
      expect(playback, findsNothing);
      await tap(close);

      await tap(find.widgetWithText(ListTile, voice.text));
      expect(savedText(voice.text), findsOneWidget);
      expect(playback, width >= 390 ? findsOneWidget : findsNothing);
      expect(
        find.descendant(of: dialog, matching: find.text('Review')),
        findsNothing,
      );
      expect(find.text('Transcribe with API'), findsNothing);
      final viewed = await store.read();
      expect(viewed.revision, before.revision);
      expect(viewed.snapshot.workspaceJson, before.snapshot.workspaceJson);
      await tap(close);

      final input = find.descendant(
        of: sheet,
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(input).controller?.text, isEmpty);
      await tester.enterText(input, clause);
      await tester.pump();
      await tap(find.widgetWithText(FilledButton, 'Review'));
      final reviewed = WorkspaceData.decode(
        (await store.read()).snapshot.workspaceJson,
      );
      expect(
        reviewed.captures.take(3).map((entry) => entry.toJson()),
        seed.captures.map((entry) => entry.toJson()),
      );
      expect(reviewed.captures.last.id, isNot(voice.id));
      expect(reviewed.captures.last.text, clause);
      expect(reviewed.captures.last.applied, isFalse);
      expect(reviewed.captures.last.audio, isNull);
      expect(tester.takeException(), isNull);
    });
  }
}
