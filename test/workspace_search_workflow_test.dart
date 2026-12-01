import 'package:easy/activities/activities.dart';
import 'package:easy/gym_session.dart';
import 'package:easy/list_pages.dart';
import 'package:easy/main.dart';
import 'package:easy/notes/desktop_note_editor.dart';
import 'package:easy/notes/note_drafts.dart';
import 'package:easy/nutrition/nutrition_model.dart';
import 'package:easy/preferences/feature_preferences.dart';
import 'package:easy/search/search.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets(
    'durable note search rejects stale results and keeps the editor draft',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final platform = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
      final now = DateTime.utc(2026, 11, 24);
      final stored = NoteItem(
        id: 'orchard',
        title: 'Orchard reference',
        body: 'A note that will be archived.',
        updated: now,
      );
      final editing = NoteItem(
        id: 'editing',
        title: 'Editor in use',
        body: 'Earlier saved text.',
        updated: now,
      );
      final newNote = NoteItem(
        id: 'tangerine',
        title: 'Tangerine added elsewhere',
        body: 'A newly saved note.',
        updated: now,
      );
      final data = WorkspaceData(
        events: [],
        tasks: [],
        notes: [stored, editing],
      );
      Future<WorkspaceStore> openStore() => openPreferenceWorkspaceStore(
        preferences: SharedPreferencesAsync(),
        key: 'easy.test.search-cross-window',
        readLegacy: () async => WorkspaceSnapshot(
          workspaceJson: data.encode(),
          gymSessionJson: const [],
          workoutPlanJson: const [],
        ),
      );
      final otherWindow = await openStore();
      final drafts = openNoteDraftStore(
        SharedPreferencesAsync(),
        usePreferences: true,
      );
      await tester.pumpWidget(
        EasyApp(
          openStore: ({required preferences, required readLegacy}) =>
              openStore(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Notes').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text(editing.title).hitTestable());
      await tester.pumpAndSettle();
      final editorFields = find.descendant(
        of: find.byType(DesktopNoteEditor),
        matching: find.byType(TextField),
      );

      Future<void> openSearch() async {
        await tester.tap(find.text('Search workspace').first);
        await tester.pumpAndSettle();
      }

      Future<void> query(String query) async {
        await tester.enterText(
          find.descendant(
            of: find.byType(WorkspaceSearchDialog),
            matching: find.byType(TextField),
          ),
          query,
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
      }

      await openSearch();
      await query('orchard');
      expect(find.text(stored.title).hitTestable(), findsOneWidget);
      final before = await otherWindow.read();
      await otherWindow.save(
        WorkspaceMutation.workspace(
          data
              .copyWith(notes: [stored.withArchive(now), editing, newNote])
              .encode(),
        ),
        expectedRevision: before.revision,
      );
      await tester.tap(find.text(stored.title).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('This result is no longer available.'), findsOneWidget);
      final searchPreferences = SearchPreferencesStore(
        SharedPreferencesAsync(),
      );
      expect((await searchPreferences.read()).recent, isEmpty);
      expect(
        tester.widget<TextField>(editorFields.first).controller!.text,
        editing.title,
      );

      const markdown = '## Live draft\n\nAvoid losing **this text**.\n';
      await tester.enterText(editorFields.last, markdown);
      await tester.pump();
      await openSearch();
      await query('orchard');
      expect(find.text('No matching records.'), findsOneWidget);
      await tester.tap(find.byTooltip('Close search').hitTestable());
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(editorFields.last).controller!.text,
        markdown,
      );

      await openSearch();
      await query('tangerine');
      await tester.tap(find.text(newNote.title).hitTestable());
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(editorFields.first).controller!.text,
        newNote.title,
      );
      expect((await searchPreferences.read()).recent, [
        SearchKey(SearchRecordKind.note, newNote.id),
      ]);
      final remembered = (await drafts.read()).drafts.singleWhere(
        (draft) => draft.note.id == editing.id,
      );
      expect(remembered.note.body, markdown);
      await otherWindow.close();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search uses full notes across focus and excludes disabled activity',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final platform = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
      final now = DateTime(2026, 11, 24, 10);
      final notes = [
        NoteItem(
          id: 'lapidary',
          title: 'Workshop materials',
          body: 'Order the quartz sample.',
          updated: now,
          category: 'personal',
        ),
      ];
      final fixture = WorkspaceData(
        events: [],
        tasks: [],
        notes: notes,
        sections: {
          'features': FeaturePreferences.preset(EasyPreset.minimal).toJson(),
          'activities': ActivityData(
            records: [
              ActivityRecord(
                id: 'hidden',
                title: 'Private shift',
                category: 'work',
                plan: ActivityWindow(now, now.add(const Duration(hours: 1))),
              ),
            ],
          ).toJson(),
        },
      );
      final app = EasyApp(
        openStore: ({required preferences, required readLegacy}) =>
            openPreferenceWorkspaceStore(
              preferences: preferences,
              readLegacy: () async => WorkspaceSnapshot(
                workspaceJson: fixture.encode(),
                gymSessionJson: const [],
                workoutPlanJson: const [],
              ),
            ),
      );

      Future<void> open() async {
        await tester.tap(find.text('Search workspace').first);
        await tester.pumpAndSettle();
      }

      Future<void> query(String needle) async {
        await tester.enterText(find.byType(TextField), needle);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      await open();
      await query('Private shift');
      expect(find.text('No matching records.'), findsOneWidget);
      await query('body:quartz');
      expect(find.text('Workshop materials'), findsOneWidget);
      await tester.tap(find.byTooltip('Add to favourites'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Workshop materials'));
      await tester.pumpAndSettle();
      expect(find.byType(WorkspaceSearchDialog), findsNothing);
      expect(find.text('Workshop materials'), findsOneWidget);
      await open();
      expect(find.text('Workshop materials'), findsWidgets);
      expect(find.byTooltip('Remove from favourites'), findsWidgets);
    },
  );

  for (final enabled in [true, false]) {
    testWidgets('search ${enabled ? 'opens' : 'hides'} meals and workouts', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final platform = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
      final date = DateTime(2026, 11, 21, 18);
      final workout = GymSession.loggedCapture(
        at: date,
        entry: GymLogEntry(id: 'row', title: 'Cable row', loggedAt: date),
      );
      final meal = NutritionMeal(
        id: 'soup',
        name: 'Weekend soup',
        eatenAt: date,
        portions: [
          NutritionPortion(
            food: NutritionFood(
              id: 'lentils',
              name: 'Cooked lentils',
              referenceAmount: 100,
              referenceUnit: NutritionUnit.grams,
            ),
            amount: 80,
            unit: NutritionUnit.grams,
          ),
        ],
      );
      final fixture = WorkspaceData(
        events: [],
        tasks: [],
        notes: [],
        sections: {
          'features': FeaturePreferences.preset(
            enabled ? EasyPreset.complete : EasyPreset.minimal,
          ).toJson(),
          'nutrition': NutritionData(
            meals: [
              meal,
              NutritionMeal(
                id: 'draft',
                name: 'Unfinished meal draft',
                eatenAt: date,
                draft: true,
              ),
            ],
          ).toJson(),
        },
      );
      await tester.pumpWidget(
        EasyApp(
          openStore: ({required preferences, required readLegacy}) =>
              openPreferenceWorkspaceStore(
                preferences: preferences,
                readLegacy: () async => WorkspaceSnapshot(
                  workspaceJson: fixture.encode(),
                  gymSessionJson: [workout.encode()],
                  workoutPlanJson: const [],
                ),
              ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> openSearch() async {
        await tester.tap(find.text('Search workspace').first);
        await tester.pumpAndSettle();
      }

      Future<void> query(String value) async {
        await tester.enterText(find.byType(TextField), value);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
      }

      await openSearch();
      await query('type:meal unfinished');
      expect(find.text('No matching records.'), findsOneWidget);
      await query('type:workout body:cable');
      if (enabled) {
        await tester.tap(find.text('Freestyle'));
        await tester.pumpAndSettle();
        expect(find.text('Cable row'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await openSearch();
      } else {
        expect(find.text('No matching records.'), findsOneWidget);
      }
      await query('type:meal body:lentils');
      if (enabled) {
        await tester.tap(find.text('Weekend soup'));
        await tester.pumpAndSettle();
        expect(find.text('Edit meal'), findsOneWidget);
        expect(find.text('Cooked lentils'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Weekend soup'), findsOneWidget);
      } else {
        expect(find.text('No matching records.'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
