import 'dart:convert';

import 'package:easy/ai/ai_runtime.dart';
import 'package:easy/ai/provider/task_breakdown_protocol.dart';
import 'package:easy/capture/capture_interpreter.dart';
import 'package:easy/task_model.dart';
import 'package:easy/tasks/task_breakdown.dart';
import 'package:easy/tasks/task_breakdown_review.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('breakdown protocol bounds the selected fields and refuses ambiguous replies', () {
    final input = AiTaskBreakdownInput(
      requestId: 'ephemeral-suggestion',
      title: ' Prepare photos ',
      reviewedNotes: ' Choose favourites\nUse the copies ',
    );
    expect(input.valid, isTrue);
    expect(input.fields, {
      'requestId': 'ephemeral-suggestion',
      'title': 'Prepare photos',
      'notes': 'Choose favourites\nUse the copies',
    });
    expect(canIncludeBreakdownNotes('a' * 1201), isFalse);
    expect(canIncludeBreakdownNotes('unexpected\u0000character'), isFalse);
    expect(input.validate('not JSON'), isNull);
    expect(input.validate('{' * 8193), isNull);
    for (final steps in <Object>[
      [],
      ['prepare photos!'],
      ['Pick the favourites', 'pick   the favourites.'],
      ['a' * 161],
      ['Open the folder\nSet a deadline'],
      ['Use bidi control \u202E here'],
      [for (var index = 0; index < 7; index++) 'Step $index'],
      [
        {'title': 'Pick the favourites', 'done': true},
      ],
      'One step',
    ]) {
      expect(
        input.validate(
          jsonEncode({'requestId': input.requestId, 'steps': steps}),
        ),
        isNull,
      );
    }
    expect(
      input.validate(
        '''{"requestId":"another-run","steps":["Choose favourite copies"]}''',
      ),
      isNull,
    );
    expect(
      input.validate(
        '''{"requestId":"ephemeral-suggestion","steps":["Choose favourite copies"],"commit":true}''',
      ),
      isNull,
    );
    expect(
      input.validate(
        '''{"requestId":"ephemeral-suggestion","steps":["Choose favourite copies", "Sort by date"]}''',
      ),
      ['Choose favourite copies', 'Sort by date'],
    );
  });

  test(
    'local approval keeps manual steps and rechecks privately disclosed notes',
    () {
      const parent = TaskItem(
        id: 'private-parent',
        title: 'Build a website and send it',
        category: 'work',
        notes: 'Original notes',
      );
      const existing = TaskItem(
        id: 'child',
        title: 'Review the images',
        parentId: 'private-parent',
        category: 'work',
      );
      final review =
          proposeTaskBreakdown(
            parent,
            existingTasks: [parent, existing],
          ).withManualStep().withModelSteps([
            'Send the website.',
            'review  the images',
            'Choose the visual assets',
            'Choose  the visual assets!',
          ], usedTaskNotes: true);
      expect(review.proposals.map((item) => item.source), [
        TaskBreakdownSource.title,
        TaskBreakdownSource.title,
        TaskBreakdownSource.manual,
        TaskBreakdownSource.model,
      ]);
      final manual = review.approve({2: 'Collect the project brief'})!;
      final model = review.approve({3: 'Check the selected assets'})!;
      const changed = TaskItem(
        id: 'private-parent',
        title: 'Build a website and send it',
        category: 'work',
        notes: 'Updated notes',
      );
      expect(
        model.createChildren(
          currentTasks: [changed, existing],
          nextId: () => 'new',
        ),
        isNull,
      );
      expect(
        manual
            .createChildren(
              currentTasks: [changed, existing],
              nextId: () => 'new',
            )!
            .single
            .title,
        'Collect the project brief',
      );
      final children = model.createChildren(
        currentTasks: [parent, existing],
        nextId: () => 'new',
      )!;
      expect(children.single.parentId, 'private-parent');
      expect(children.single.title, 'Check the selected assets');
      expect(children.single.notes, isNull);
      expect(children.single.done, isFalse);
      expect(review.approve({3: 'Review the images!'}), isNull);
    },
  );

  for (final host in AiRuntimeHost.values) {
    test(
      '$host requests only the selected title and explicitly approved notes',
      () async {
        final fixture = _AiFixture(host);
        final runtime = await fixture.open(_paid);
        final declined = await fixture.run(
          runtime,
          consent: (_) async => false,
        );
        expect(declined.status, AiRunStatus.declined);
        expect(fixture.calls, isEmpty);

        for (final notes in [null, 'Send the draft to the editor']) {
          String? approvedId;
          final result = await fixture.run(
            runtime,
            notes: notes,
            consent: (preview) async {
              expect(preview.endpoint.host, 'my-gateway.test');
              expect(preview.reserveMicros, 8704);
              expect(preview.fields.keys, [
                'requestId',
                'title',
                if (notes != null) 'notes',
              ]);
              expect(preview.fields['notes'], notes);
              approvedId = preview.fields['requestId'] as String;
              expect(approvedId, matches(r'^[A-Za-z0-9_-]{22}$'));
              return true;
            },
          );
          expect(result.value, ['List the main sections', 'Write the draft']);
          expect(result.status, AiRunStatus.ready);
          expect(fixture.calls.last['requestId'], approvedId);
          expect(fixture.stored!.value, isNot(contains(approvedId!)));
          expect(fixture.calls.last['notes'], notes);
          expect(fixture.calls.last.keys, [
            'requestId',
            'title',
            if (notes != null) 'notes',
          ]);
        }
        expect(
          fixture.calls.map((fields) => fields['requestId']).toSet(),
          hasLength(2),
        );
        expect(runtime.budget.chargedMicros, 24);
        expect(runtime.budget.reservedMicros, 0);
        expect(
          fixture.stored!.value,
          isNot(contains('Send the draft to the editor')),
        );
        expect(
          fixture.stored!.value,
          isNot(contains('Outline the release notes')),
        );
      },
    );
  }

  test(
    'the local route still reviews and abstains after bad or stale results',
    () async {
      final fixture = _AiFixture(AiRuntimeHost.native);
      final runtime = await fixture.open(
        const AiRuntimeSettings(
          route: AiRoute.local,
          localModel: 'local-test',
          confirmLocal: false,
          localCaptureJsonSchema: true,
        ),
      );
      final declined = await fixture.run(runtime, consent: (_) async => false);
      expect(declined.status, AiRunStatus.declined);
      expect(fixture.calls, isEmpty);
      fixture.invalid = true;
      expect((await fixture.run(runtime)).value, isNull);
      expect(fixture.calls, hasLength(1));
      fixture.invalid = false;
      fixture.changeAfterDispatch = true;
      expect((await fixture.run(runtime)).status, AiRunStatus.stale);
      expect(fixture.calls, hasLength(2));
      expect(runtime.budget.chargedMicros, 0);
    },
  );

  test(
    'plain loopback stays available without the structured setting',
    () async {
      final fixture = _AiFixture(AiRuntimeHost.native);
      final runtime = await fixture.open(
        const AiRuntimeSettings(route: AiRoute.local, localModel: 'local-test'),
      );
      expect((await fixture.run(runtime)).status, AiRunStatus.ready);
      expect(fixture.calls, hasLength(1));
    },
  );

  testWidgets(
    'a compact review keeps typed and suggested steps editable and unchecked',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 660);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const task = TaskItem(
        id: 'private-task',
        title: 'Prepare release notes',
        category: 'work',
        notes: 'Use finished tickets',
      );
      TaskBreakdownApproval? approval;
      final notesChoices = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return TextButton(
                  onPressed: () async =>
                      approval = await showTaskBreakdownReview(
                        context,
                        review: proposeTaskBreakdown(task),
                        canIncludeTaskNotes: true,
                        onSuggest: (_, {required includeTaskNotes}) async {
                          notesChoices.add(includeTaskNotes);
                          if (includeTaskNotes) {
                            return (
                              steps: const <String>[],
                              message: 'No new steps were available.',
                            );
                          }
                          return (
                            steps: [
                              'Write a first draft',
                              'Collect finished tickets',
                            ],
                            message: null,
                          );
                        },
                      ),
                  child: const Text('Open'),
                );
              },
            ),
          ),
        ),
      );
      await _tap(tester, 'Open');
      expect(notesChoices, isEmpty);
      await _tap(tester, 'Add a step');
      final manual = find.byKey(const ValueKey('breakdown-title-0'));
      await tester.enterText(manual, 'Collect finished tickets');
      await _tap(tester, 'Include task notes');
      await _tap(tester, 'Suggest with AI');
      expect(notesChoices, [true]);
      expect(find.text('No new steps were available.'), findsOneWidget);
      expect(
        tester.widget<TextField>(manual).controller!.text,
        'Collect finished tickets',
      );
      await _tap(tester, 'Include task notes');
      await _tap(tester, 'Suggest with AI');
      expect(notesChoices, [true, false]);
      expect(find.text('AI suggestion'), findsOneWidget);
      expect(
        tester.widget<TextField>(manual).controller!.text,
        'Collect finished tickets',
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Add selected'),
            )
            .onPressed,
        isNull,
      );
      final proposed = find.byKey(const ValueKey('breakdown-title-1'));
      await tester.enterText(proposed, 'Outline the main changes');
      await tester.tap(find.byType(Checkbox).last);
      await tester.pumpAndSettle();
      expect(approval, isNull);
      await _tap(tester, 'Add selected');
      expect(approval?.titles, ['Outline the main changes']);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _tap(WidgetTester tester, String label) async {
  final widget = find.text(label);
  await tester.ensureVisible(widget);
  await tester.tap(widget);
  await tester.pumpAndSettle();
}

const _paid = AiRuntimeSettings(
  route: AiRoute.api,
  apiBaseUrl: 'https://my-gateway.test/v1',
  apiModel: 'fixture-text',
  monthlyCapMicros: 40000000,
  inputMicrosPerMillion: 1000000,
  outputMicrosPerMillion: 1000000,
  includeOptionalMetadata: true,
);

class _AiFixture {
  _AiFixture(this.host);

  final AiRuntimeHost host;
  final time = DateTime.utc(2026, 11, 15, 10);
  final calls = <Map<String, dynamic>>[];
  AiStoredState? stored;
  bool invalid = false;
  bool changeAfterDispatch = false;
  int revision = 2;

  Future<AiRuntime> open(AiRuntimeSettings settings) async {
    final runtime = AiRuntime(
      host: host,
      read: () async => stored,
      compareAndSwap: (expected, value) async {
        if ((stored?.revision ?? 0) != expected) return null;
        stored = AiStoredState(revision: expected + 1, value: value);
        return stored!.revision;
      },
      clock: () => time,
      transport: MockClient((request) async {
        final wire = jsonDecode(request.body) as Map;
        final messages = wire['messages'] as List;
        final fields = jsonDecode(
          (messages[1] as Map)['content'] as String,
        ) as Map<String, dynamic>;
        calls.add(fields);
        expect(request.followRedirects, isFalse);
        if (settings.route == AiRoute.local) {
          expect(request.headers.containsKey('authorization'), isFalse);
          if (settings.localCaptureJsonSchema) {
            final format = wire['response_format'] as Map;
            expect(format['type'], 'json_schema');
            final schema = (format['json_schema'] as Map)['schema'] as Map;
            expect(schema['required'], ['requestId', 'steps']);
            expect(schema['additionalProperties'], isFalse);
            final properties = schema['properties'] as Map;
            expect(properties['requestId'], {
              'enum': [fields['requestId']],
            });
            expect((properties['steps'] as Map)['maxItems'], 6);
          } else {
            expect(wire.containsKey('response_format'), isFalse);
          }
        } else {
          expect(
            request.headers['authorization'],
            'Bearer synthetic-fixture-key',
          );
          expect(wire['response_format'], {'type': 'json_object'});
          expect(stored!.value, contains('"state":"reserved"'));
        }
        expect(fields.containsKey('timezone'), isFalse);
        expect(fields['title'], 'Outline the release notes');
        if (changeAfterDispatch) revision++;
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'requestId': invalid ? 'wrong-reply' : fields['requestId'],
                    'steps': ['List the main sections', 'Write the draft'],
                  }),
                },
              },
            ],
            'usage': {'prompt_tokens': 8, 'completion_tokens': 4},
          }),
          200,
        );
      }),
    );
    addTearDown(runtime.dispose);
    expect(
      await runtime.saveSettings(
        settings,
        apiKey: settings.route == AiRoute.api ? 'synthetic-fixture-key' : null,
      ),
      AiSettingsSaveStatus.saved,
    );
    return runtime;
  }

  Future<AiRuntimeOutcome<List<String>>> run(
    AiRuntime runtime, {
    String? notes,
    AiAuthorize? consent,
  }) => runtime.runTaskBreakdown(
    source: CaptureInput(
      id: 'private-task',
      revision: revision,
      text: 'Outline the release notes',
      context: CaptureContext(anchor: time, timezone: 'Europe/London'),
    ),
    reviewedNotes: notes,
    currentRevision: (_) => (sourceRevision: revision, contextRevision: 0),
    authorize: consent ?? (_) async => true,
  );
}
