import 'dart:convert';

import 'package:easy/ai/ai_runtime.dart';
import 'package:easy/capture/capture_interpreter.dart';
import 'package:easy/capture/capture_review_sheet.dart';
import 'package:easy/capture_text.dart';
import 'package:easy/categories/workspace_categories.dart';
import 'package:easy/main.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _labels = {
  'work': 'Work',
  'personal': 'Personal',
  'gym': 'Gym',
  'work-projects': 'Projects',
  'personal-projects': 'Projects',
};
const _paths = {
  'work-projects': 'Work / Projects',
  'personal-projects': 'Personal / Projects',
};
final _referenceBody = List.filled(700, 'guide / section').join(' ');
String get _referenceCapture => 'Note: Reference guide\n$_referenceBody';

CaptureInput _input(String text, {Map<String, String> paths = _paths}) =>
    CaptureInput(
      id: 'capture-category-paths',
      revision: 2,
      text: text,
      context: CaptureContext(
        anchor: DateTime(2026, 12, 1, 12),
        revision: 7,
        categories: _labels,
        categoryPaths: paths,
        focusCategory: 'gym',
      ),
    );

void main() {
  test('a long literal note preserves its separators in a large catalog', () {
    final labels = {
      ..._labels,
      for (var i = 0; i < 1024; i++) 'catalog-$i': 'Category $i',
    };
    final literal = '$_referenceBody “Reference / Work”';
    expect(parseCaptureCategoryTarget(literal, labels, paths: _paths), (
      text: literal,
      category: null,
      ambiguous: false,
    ));
    expect(
      parseCaptureCategoryTarget(
        '$literal /Work / Projects',
        labels,
        paths: _paths,
      ),
      (text: literal, category: 'work-projects', ambiguous: false),
    );
    expect(
      parseCaptureCategoryTarget('$literal /Projects', labels, paths: _paths),
      (text: literal, category: null, ambiguous: true),
    );

    final input = CaptureInput(
      id: 'long-reference',
      revision: 1,
      text: _referenceCapture,
      context: CaptureContext(
        anchor: DateTime(2026, 12, 1),
        categories: labels,
        categoryPaths: _paths,
      ),
    );
    final review = interpretCapture(input);
    final draft = review.proposals.single.draft as CaptureNoteDraft;
    expect(draft.title, 'Reference guide');
    expect(draft.body, _referenceBody);
    expect(draft.category, isNull);
    expect(captureEnrichmentChoices(input), isEmpty);
  });

  test('review resolves named paths and keeps duplicate leaves ambiguous', () {
    final input = _input(
      'Go for a run / Work/Projects; '
      'Task in Personal / Projects: Draft site leads; '
      'Event in Work / Projects: Handoff tomorrow from 14:30 to 15:15; '
      'Task in Projects: Write the outline; Task: Update the outline /Projects; '
      'Task in Gym: Draft the outline /Work/Projects',
    );
    final review = interpretCapture(input);
    expect(review.issues, isEmpty);
    expect(review.proposals.map((item) => item.draft.category), [
      'work-projects',
      'personal-projects',
      'work-projects',
      null,
      null,
      null,
    ]);
    expect(review.proposals.first.draft.title, 'Go for a run');
    expect(
      review.proposals.first.evidence['category']?.provenance,
      CaptureProvenance.explicit,
    );
    expect(
      review.proposals.first.evidence['category']?.span?.textFrom(input.text),
      'Work/Projects',
    );
    final event = review.proposals[2].draft as CaptureEventDraft;
    expect(event.start, DateTime(2026, 12, 2, 14, 30));
    expect(event.end, DateTime(2026, 12, 2, 15, 15));
    for (final blocked in review.proposals.skip(3)) {
      expect(blocked.isReady, isFalse);
      expect(blocked.issues.single.code, CaptureIssueCode.ambiguousCategory);
    }
    expect(captureEnrichmentChoices(input), isEmpty);
    final literal = interpretCapture(
      _input('Read https://example.test/work-projects'),
    );
    expect(
      literal.proposals.single.draft.title,
      'Read https://example.test/work-projects',
    );
    expect(review.isCurrentFor(input), isTrue);
    expect(
      review.isCurrentFor(
        _input(
          input.text,
          paths: {..._paths, 'work-projects': 'Renamed Work / Projects'},
        ),
      ),
      isFalse,
    );
  });

  test(
    'provider receives neither local category paths nor grounded clauses',
    () async {
      final input = _input(
        'Go for a run /Sensitive Team/Projects; Task: Draft the summary',
        paths: {..._paths, 'work-projects': 'Sensitive Team / Projects'},
      );
      AiStoredState? stored;
      final requests = <http.Request>[];
      final disclosures = <Map<String, dynamic>>[];
      final transport = MockClient((request) async {
        requests.add(request);
        final envelope = jsonDecode(request.body) as Map<String, dynamic>;
        final user =
            (envelope['messages'] as List).last as Map<String, dynamic>;
        final fields =
            jsonDecode(user['content'] as String) as Map<String, dynamic>;
        disclosures.add(fields);
        final categories = fields['categoryIds'] as Map<String, dynamic>;
        final category = categories.containsKey('personal-projects')
            ? 'personal-projects'
            : 'personal';
        final reply = {
          'version': 2,
          'captureId': fields['captureId'],
          'sourceRevision': 0,
          'contextRevision': 0,
          'suggestions': [
            {'clause': 1, 'kind': 'category', 'category': category},
          ],
        };
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': jsonEncode(reply)},
              },
            ],
          }),
          200,
        );
      });
      addTearDown(transport.close);
      final runtime = AiRuntime(
        transport: transport,
        read: () async => stored,
        compareAndSwap: (revision, value) async {
          if (revision != (stored?.revision ?? 0)) return null;
          final update = AiStoredState(revision: revision + 1, value: value);
          stored = update;
          return update.revision;
        },
      );
      addTearDown(runtime.dispose);
      AiCaptureRevision? lookup(String id) => id == input.id
          ? (
              sourceRevision: input.revision,
              contextRevision: input.context.revision,
            )
          : null;
      final offline = await runtime.runCapture(
        input: input,
        currentRevision: lookup,
        authorize: (_) async =>
            throw StateError('Unexpected authorization while offline.'),
      );
      expect(offline.source, AiRoute.offline);
      expect(requests, isEmpty);
      for (final includeMetadata in [false, true]) {
        expect(
          await runtime.saveSettings(
            AiRuntimeSettings(
              route: AiRoute.local,
              localBaseUrl: 'http://127.0.0.1:11981/v1',
              localModel: 'fixture',
              includeOptionalMetadata: includeMetadata,
            ),
          ),
          AiSettingsSaveStatus.saved,
        );
        if (!includeMetadata) {
          final literal = _input(_referenceCapture);
          final localOnly = await runtime.runCapture(
            input: literal,
            currentRevision: (id) => id == literal.id
                ? (
                    sourceRevision: literal.revision,
                    contextRevision: literal.context.revision,
                  )
                : null,
            authorize: (_) async =>
                throw StateError('Literal note must stay on device.'),
          );
          expect(localOnly.source, AiRoute.offline);
          expect(requests, isEmpty);
          expect(
            (localOnly.value!.proposals.single.draft as CaptureNoteDraft).body,
            _referenceBody,
          );
        }
        final before = requests.length;
        final reviewed = await runtime.runCapture(
          input: input,
          currentRevision: lookup,
          authorize: (preview) async {
            expect(
              jsonEncode(preview.fields),
              isNot(contains('Sensitive Team')),
            );
            expect(preview.reserveMicros, isNull);
            return true;
          },
        );
        expect(requests, hasLength(before + 1));
        final request = requests.last;
        expect(request.url.host, '127.0.0.1');
        expect(request.headers['authorization'], isNull);
        expect(request.body, isNot(contains('Sensitive Team')));
        expect(request.body, isNot(contains('categoryPaths')));
        final fields = disclosures.last;
        expect(
          fields['categoryIds'],
          includeMetadata
              ? _labels
              : {'work': 'Work', 'personal': 'Personal', 'gym': 'Gym'},
        );
        final clauses = fields['clauses'] as List;
        expect(clauses.single['clause'], 1);
        expect(clauses.single['text'], 'Task: Draft the summary');
        expect(reviewed.status, AiRunStatus.ready);
        expect(reviewed.value!.input, same(input));
        expect(reviewed.value!.proposals.map((item) => item.draft.category), [
          'work-projects',
          includeMetadata ? 'personal-projects' : 'personal',
        ]);
        expect(reviewed.value!.proposals.last.requiresSelection, isTrue);
      }
      expect(runtime.budget.committedMicros, 0);
    },
  );

  testWidgets(
    'capture review saves the typed path and asks about the duplicate leaf',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      final categories = WorkspaceCategories.defaults()
          .withCategory(
            WorkspaceCategory(
              id: 'work-projects',
              label: 'Projects',
              parentId: 'work',
              colorArgb: 0xff44624e,
            ),
          )
          .withCategory(
            WorkspaceCategory(
              id: 'personal-projects',
              label: 'Projects',
              parentId: 'personal',
              colorArgb: 0xff715638,
            ),
          );
      final workspace = WorkspaceData(
        tasks: [],
        events: [],
        notes: [],
        sections: {'categories': categories.toJson()},
      );
      const key = 'easy.test.qualified-capture-category';
      final observer = await openPreferenceWorkspaceStore(
        preferences: SharedPreferencesAsync(),
        key: key,
        readLegacy: () async => WorkspaceSnapshot(
          workspaceJson: workspace.encode(),
          gymSessionJson: [],
          workoutPlanJson: [],
        ),
      );
      await tester.pumpWidget(
        EasyApp(
          openStore: ({required preferences, required readLegacy}) =>
              openPreferenceWorkspaceStore(
                preferences: preferences,
                readLegacy: readLegacy,
                key: key,
              ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('Add item'));
      await tap(find.byTooltip('Open capture review'));
      final sheet = find.byType(CaptureReviewSheet);
      await tester.enterText(
        find.descendant(of: sheet, matching: find.byType(TextField)),
        'Go for a run /Work/Projects; Task in Projects: Draft the outline',
      );
      await tap(find.widgetWithText(FilledButton, 'Review'));
      expect(
        tester
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, 'Go for a run'),
            )
            .value,
        isTrue,
      );
      final draft = WorkspaceData.decode(
        (await observer.read()).snapshot.workspaceJson,
      );
      expect(draft.tasks, isEmpty);
      expect(draft.captures.single.applied, isFalse);
      final unresolved = find.widgetWithText(
        CheckboxListTile,
        'Draft the outline',
      );
      expect(tester.widget<CheckboxListTile>(unresolved).onChanged, isNull);
      await tap(find.widgetWithText(FilledButton, 'Add 1 item'));
      expect(sheet, findsNothing);
      final saved = WorkspaceData.decode(
        (await observer.read()).snapshot.workspaceJson,
      );
      expect(saved.tasks.single.title, 'Go for a run');
      expect(saved.tasks.single.category, 'work-projects');

      await tap(find.byTooltip('Add item'));
      await tap(find.byTooltip('Open capture review'));
      await tester.enterText(
        find.descendant(of: sheet, matching: find.byType(TextField)),
        _referenceCapture,
      );
      await tap(find.widgetWithText(FilledButton, 'Review'));
      expect(find.text('Review with AI'), findsNothing);
      final checking = WorkspaceData.decode(
        (await observer.read()).snapshot.workspaceJson,
      );
      expect(checking.notes, isEmpty);
      await tap(find.widgetWithText(FilledButton, 'Add 1 item'));
      final finalData = WorkspaceData.decode(
        (await observer.read()).snapshot.workspaceJson,
      );
      expect(finalData.notes.single.title, 'Reference guide');
      expect(finalData.notes.single.body, _referenceBody);
      expect(
        finalData.captures.any(
          (capture) => capture.applied && capture.text == _referenceCapture,
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await observer.close();
    },
  );
}
