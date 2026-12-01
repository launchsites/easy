import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:easy/ai/ai_budget.dart';
import 'package:easy/ai/ai_runtime.dart';
import 'package:easy/ai/ai_settings_page.dart';
import 'package:easy/ai/vision/vision_image.dart';
import 'package:easy/capture/capture_interpreter.dart';
import 'package:easy/capture/voice_samples.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, cap, prior, daily) in [
    ('roomy', 40000000, 15000000, 5),
    ('tight', 4000000, 200000, 1),
    ('paused', 2000000, 100000, 0),
  ]) {
    test('$name allowance after approved task, photo and voice work', () async {
      final fixture = _Replay(
        cap: cap,
        prior: prior,
        omitEstimateUsage: daily == 1,
      );
      final runtime = await fixture.open();
      final image = await _image();
      final quote = await fixture.previewMixed(runtime, image);
      expect(quote, [51200, 51200, _voicePrice]);
      expect(fixture.requests, ['task', 'photo', 'voice']);
      expect(runtime.budget.chargedMicros, prior + _mixedSpend);
      expect(runtime.budget.fixedPriceMicros, _voicePrice);
      expect(runtime.budget.fixedPriceCalls, 1);
      expect(runtime.budget.missingUsageCalls, 0);

      final initialPace = runtime.paidAllowance.estimatePace;
      expect(initialPace?.dailyAttempts ?? 0, daily);
      if (daily > 0) {
        expect(initialPace!.minimumMinutes, daily == 1 ? 120 : 60);
      }
      final automatic = await fixture.estimate(runtime, 'first');
      expect(
        automatic.status,
        daily == 0 ? AiRunStatus.blocked : AiRunStatus.ready,
      );
      expect(
        (await fixture.estimate(runtime, 'same-minute')).status,
        AiRunStatus.blocked,
      );
      expect(fixture.requests, [
        'task',
        'photo',
        'voice',
        if (daily > 0) 'estimate',
      ]);
      expect(runtime.budget.reservedMicros, 0);
      if (daily == 0) {
        expect(fixture.estimateQuote, isNull);
        expect(runtime.pendingEstimates, isEmpty);
        expect(runtime.budget.chargedMicros, prior + _mixedSpend);
      } else {
        expect(automatic.value!.requiresReview, isTrue);
        expect(runtime.pendingEstimates, hasLength(1));
        final pending = runtime.pendingEstimates.single;
        expect(pending.taskId, 'private-estimate-first');
        expect(pending.sourceRevision, 72);
        expect(pending.contextRevision, 46);
        expect(fixture.estimateLimit, daily == 1 ? 128 : 512);
        expect(fixture.requestedRange, daily > 1);
        expect(runtime.budget.missingUsageCalls, daily == 1 ? 1 : 0);
        if (daily == 1) {
          expect(fixture.estimateQuote, inInclusiveRange(1, 51199));
          expect(
            runtime.budget.chargedMicros,
            prior + _mixedSpend + fixture.estimateQuote!,
          );
        } else {
          expect(fixture.estimateQuote, 51200);
          expect(runtime.budget.chargedMicros, prior + _mixedSpend + 2900);
        }
      }
      expect(runtime.budget.committedMicros, lessThanOrEqualTo(cap));
      expect(fixture.stored.value, isNot(contains(_syntheticKey)));
      expect(fixture.stored.value, isNot(contains('Write the private brief')));
      expect(fixture.stored.value, isNot(contains('Private meal label')));
      expect(
        fixture.stored.value,
        isNot(contains('Discuss the private project')),
      );

      if (daily == 5) {
        fixture.at = _now.add(const Duration(minutes: 59));
        expect(
          (await fixture.estimate(runtime, 'too-early')).status,
          AiRunStatus.blocked,
        );
        fixture.at = _now.add(const Duration(hours: 1));
        expect(
          (await fixture.estimate(runtime, 'next-hour')).status,
          AiRunStatus.ready,
        );
        expect(
          fixture.requests.where((request) => request == 'estimate'),
          hasLength(2),
        );
      } else if (daily == 1) {
        fixture.at = _now.add(const Duration(hours: 2));
        expect(
          (await fixture.estimate(runtime, 'daily-limit')).status,
          AiRunStatus.blocked,
        );
        fixture.at = _now.add(const Duration(days: 1));
        expect(
          (await fixture.estimate(runtime, 'following-day')).status,
          AiRunStatus.ready,
        );
        expect(
          fixture.requests.where((request) => request == 'estimate'),
          hasLength(2),
        );
      }
    });
  }

  test('settled photo and task costs can block an unaffordable WAV before approval', () async {
    final fixture = _Replay(cap: 250000, prior: 0);
    final runtime = await fixture.open();
    final image = await _image();
    expect(
      (await fixture.task(runtime, (_) async => true)).status,
      AiRunStatus.ready,
    );
    expect(
      (await fixture.photo(runtime, image, (_) async => true)).status,
      AiRunStatus.ready,
    );
    final voice = await fixture.voice(
      runtime,
      (_) async => fail('Blocked WAV must not prompt.'),
    );
    expect(voice.status, AiRunStatus.blocked);
    expect(voice.message, contains('allowance'));
    expect(fixture.requests, ['task', 'photo']);
    expect(runtime.budget.chargedMicros, 42500);
    expect(runtime.budget.fixedPriceCalls, 0);
    expect(runtime.budget.reservedMicros, 0);
  });

  testWidgets(
    'allowance card distinguishes fixed fees, holds and provider overage',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 650);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const limit = 4000000;
      final ledger = AiBudgetLedger(
        monthlyCapMicros: limit,
        currency: 'GBP',
        clock: () => _now,
      );
      void quote(String id) => ledger.reserve(
        AiBudgetRequest(
          id: id,
          maxInputTokens: 99000,
          maxOutputTokens: 1000,
          price: _seedPrice,
        ),
      );
      ledger.reserve(
        const AiBudgetRequest.fixedGbp(id: 'voice', maximumMicros: _voicePrice),
      );
      ledger.settle('voice');
      quote('missing');
      ledger.settle('missing');
      quote('reported-overage');
      ledger.settle(
        'reported-overage',
        actual: const AiTokenUsage(inputTokens: 200000, outputTokens: 0),
      );
      quote('current-hold');
      final state = AiStoredState(
        revision: 1,
        value: _encoded(
          ledger,
          const AiRuntimeSettings(monthlyCapMicros: limit),
        ),
      );
      final runtime = AiRuntime(
        read: () async => state,
        compareAndSwap: (_, _) async => null,
        clock: () => _now,
      );
      addTearDown(runtime.dispose);
      await tester.pumpWidget(
        MaterialApp(home: AiSettingsPage(runtime: runtime)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Saved limit'), findsOneWidget);
      for (final marker in [
        'Charged',
        'Available',
        'Month-end forecast',
        'Held',
      ]) {
        expect(find.text(marker), findsOneWidget);
      }
      expect(
        find.textContaining('Fixed-price requests counted'),
        findsOneWidget,
      );
      expect(
        find.textContaining('1 request without reported usage'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Provider-reported usage exceeded'),
        findsOneWidget,
      );
      expect(runtime.budget.fixedPriceCalls, 1);
      expect(runtime.budget.providerOverageCalls, 1);
      expect(runtime.budget.missingUsageCalls, 1);
      expect(runtime.budget.reservedMicros, 100000);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'manual estimate validates locally while disclosing only an opaque ID',
    () async {
      final fixture = _Replay(cap: 40000000, prior: 0);
      final runtime = await fixture.open();
      const taskId = 'private-estimate-manual';
      const title = 'Prepare the launch plan';
      String? disclosedId;
      var revision = 51600015;
      const contextRevision = 68100210;
      final source = CaptureInput(
        id: taskId,
        revision: revision,
        text: title,
        context: CaptureContext(anchor: _now, revision: contextRevision),
      );
      Future<AiRuntimeOutcome<AiDurationReview>> run({bool change = false}) =>
          runtime.runEstimate(
            source: source,
            input: AiEstimateInput(title: title),
            currentRevision: (id) {
              expect(id, taskId);
              return (
                sourceRevision: revision,
                contextRevision: contextRevision,
              );
            },
            authorize: (review) async {
              disclosedId = review.fields['captureId'] as String;
              expect(disclosedId, isNot(contains(taskId)));
              expect(disclosedId, matches(r'^[A-Za-z0-9_-]{22}$'));
              expect(review.fields['sourceRevision'], 0);
              expect(review.fields['contextRevision'], 0);
              if (change) revision++;
              return true;
            },
          );
      expect((await run()).status, AiRunStatus.ready);
      expect(disclosedId, fixture.estimateWireId);
      expect(fixture.stored.value, isNot(contains(disclosedId!)));
      expect((await run(change: true)).status, AiRunStatus.stale);
      expect(fixture.requests, ['estimate']);
    },
  );

  testWidgets('visible automatic pace does not start a provider request', (
    tester,
  ) async {
    final fixture = _Replay(cap: 40000000, prior: 15252500);
    final runtime = await fixture.open();
    await tester.pumpWidget(
      MaterialApp(home: AiSettingsPage(runtime: runtime)),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Up to 5 automatic estimates a day'),
      findsOneWidget,
    );
    expect(find.textContaining('At least 60 minutes apart'), findsOneWidget);
    expect(fixture.requests, isEmpty);
  });

  test(
    'approved retry after cancellation sends a new opaque estimate ID',
    () async {
      final first = Completer<(http.AbortableRequest, http.StreamedResponse)>();
      final lateReply = Completer<http.StreamedResponse>();
      final fixture = _Replay(
        cap: 40000000,
        prior: 0,
        onEstimate: (request, response) async {
          if (first.isCompleted) return response;
          first.complete((request, response));
          return lateReply.future;
        },
      );
      final runtime = await fixture.open();
      const taskId = 'private-estimate-cancelled-task';
      const title = 'Outline the project notes';
      final approvedIds = <String>[];
      Future<AiRuntimeOutcome<AiDurationReview>> run() => runtime.runEstimate(
        source: _source(taskId, title),
        input: AiEstimateInput(title: title),
        currentRevision: (id) {
          expect(id, taskId);
          return _live(id);
        },
        authorize: (preview) async {
          approvedIds.add(preview.fields['captureId'] as String);
          return true;
        },
      );

      final pending = run();
      final (request, response) = await first.future;
      final held = runtime.budget.reservedMicros;
      expect(held, isPositive);
      runtime.cancelCurrent();
      await request.abortTrigger!;
      expect((await pending).status, AiRunStatus.declined);
      expect(runtime.budget.reservedMicros, 0);
      expect(runtime.budget.chargedMicros, held);

      expect((await run()).status, AiRunStatus.ready);
      lateReply.complete(response);
      expect(fixture.requests, ['estimate', 'estimate']);
      expect(approvedIds.toSet(), hasLength(2));
      expect(fixture.estimateWireId, approvedIds.last);
      expect(runtime.pendingEstimates, isEmpty);
      expect(runtime.budget.reservedMicros, 0);
      expect(runtime.budget.missingUsageCalls, 1);
      expect(runtime.budget.chargedMicros, held + 2900);
    },
  );
}

Future<AiVisionImage> _image() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xffb7d2bd), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(4, 2);
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return await prepareAiVisionImage(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } finally {
    image.dispose();
    picture.dispose();
  }
}

const _voicePrice = 210000;
const _mixedSpend = 252500;
const _syntheticKey = 'synthetic-mixed-test-key';
final _now = DateTime.utc(2026, 6, 15, 10);
const _seedPrice = AiPrice(
  currency: 'GBP',
  inputMicrosPerMillion: 1000000,
  outputMicrosPerMillion: 1000000,
);

String _encoded(AiBudgetLedger ledger, AiRuntimeSettings settings) =>
    jsonEncode({
      'version': 1,
      'settings': settings.toJson(),
      'budget': jsonDecode(ledger.encode()),
    });

CaptureInput _source(String id, String text) => CaptureInput(
  id: id,
  revision: 1,
  text: text,
  context: CaptureContext(anchor: _now, timezone: 'Europe/London'),
);

AiCaptureRevision _live(String _) => (sourceRevision: 1, contextRevision: 0);

class _Replay extends http.BaseClient {
  _Replay({
    required this.cap,
    required this.prior,
    this.omitEstimateUsage = false,
    this.onEstimate,
  });

  final int cap;
  final int prior;
  final bool omitEstimateUsage;
  final Future<http.StreamedResponse> Function(
    http.AbortableRequest,
    http.StreamedResponse,
  )?
  onEstimate;
  final requests = <String>[];
  var at = _now;
  late AiStoredState stored;
  int? estimateQuote;
  int? estimateLimit;
  bool? requestedRange;
  String? estimateWireId;

  Future<AiRuntime> open() async {
    final options = AiRuntimeSettings(
      route: AiRoute.api,
      apiBaseUrl: 'https://mixed-gateway.test/v1',
      apiModel: 'fixture-model',
      maxInputTokens: 4096,
      maxOutputTokens: 512,
      monthlyCapMicros: cap,
      inputMicrosPerMillion: 10000000,
      outputMicrosPerMillion: 20000000,
      allowEstimates: true,
      automaticEstimates: true,
      adaptiveEstimatePacing: true,
      allowMealVision: true,
      imageInputTokenCeiling: 1024,
      allowCloudTranscription: true,
      cloudTranscriptionModel: 'fixture-speech',
      cloudTranscriptionMaxMicros: _voicePrice,
    );
    final ledger = AiBudgetLedger(
      monthlyCapMicros: cap,
      currency: 'GBP',
      clock: () => at,
    );
    if (prior > 0) {
      ledger.reserve(
        AiBudgetRequest(
          id: 'earlier-usage',
          maxInputTokens: prior,
          maxOutputTokens: 1,
          price: _seedPrice,
        ),
      );
      ledger.settle(
        'earlier-usage',
        actual: AiTokenUsage(inputTokens: prior, outputTokens: 0),
      );
    }
    stored = AiStoredState(revision: 1, value: _encoded(ledger, options));
    final vault = AiSessionCredentialVault();
    await vault.write(options.apiCredentialReference!, _syntheticKey);
    final runtime = AiRuntime(
      read: () async => stored,
      compareAndSwap: (expected, value) async {
        if (stored.revision != expected) return null;
        stored = AiStoredState(revision: expected + 1, value: value);
        return stored.revision;
      },
      transport: this,
      clock: () => at,
      vault: vault,
    );
    addTearDown(runtime.dispose);
    expect(await runtime.load(), isTrue);
    return runtime;
  }

  Future<List<int>> previewMixed(AiRuntime runtime, AiVisionImage image) async {
    final quotes = <int>[];
    expect(
      (await photo(runtime, image, (_) async => false)).status,
      AiRunStatus.declined,
    );
    expect(requests, isEmpty);
    expect(
      (await task(runtime, (preview) async {
        expect(preview.fields.keys, ['requestId', 'title']);
        quotes.add(preview.reserveMicros!);
        return true;
      })).status,
      AiRunStatus.ready,
    );
    expect(
      (await photo(runtime, image, (preview) async {
        expect(preview.image.digest, image.digest);
        quotes.add(preview.reserveMicros!);
        return true;
      })).status,
      AiRunStatus.ready,
    );
    expect(
      (await voice(runtime, (preview) async {
        expect(preview.duration, const Duration(seconds: 1));
        quotes.add(preview.reserveMicros);
        return true;
      })).status,
      AiRunStatus.ready,
    );
    return quotes;
  }

  Future<AiRuntimeOutcome<List<String>>> task(
    AiRuntime runtime,
    AiAuthorize authorize,
  ) => runtime.runTaskBreakdown(
    source: _source('private-parent-id', 'Write the private brief'),
    currentRevision: _live,
    authorize: authorize,
  );

  Future<AiRuntimeOutcome<MealVisionReview>> photo(
    AiRuntime runtime,
    AiVisionImage image,
    Future<bool> Function(MealVisionTransmission) authorize,
  ) => runtime.runMealVision(
    source: _source('private-meal-id', 'Private meal label'),
    image: image,
    currentRevision: _live,
    authorize: authorize,
  );

  Future<AiRuntimeOutcome<String>> voice(
    AiRuntime runtime,
    Future<bool> Function(AiVoiceTranscriptionPreview) authorize,
  ) => runtime.runVoiceTranscription(
    source: _source('private-voice-id', 'Discuss the private project'),
    wave: (VoiceSamples()..add(Uint8List(32000))).toWav(),
    currentRevision: _live,
    authorize: authorize,
  );

  Future<AiRuntimeOutcome<AiPendingEstimate>> estimate(
    AiRuntime runtime,
    String id,
  ) => runtime.runAutomaticEstimate(
    candidate: AiEnrichmentCandidate(
      taskId: 'private-estimate-$id',
      title: 'Outline the project notes',
      sourceRevision: 72,
      contextRevision: 46,
      sampleDurationsMinutes: [20, 30],
    ),
    currentRevision: (_) => (sourceRevision: 72, contextRevision: 46),
  );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.host, 'mixed-gateway.test');
    expect(request.followRedirects, isFalse);
    expect(request.headers['authorization'], 'Bearer $_syntheticKey');
    final reserved = AiBudgetLedger.decode(
      jsonEncode((jsonDecode(stored.value) as Map)['budget']),
      clock: () => at,
    ).report().reservedMicros;
    expect(reserved, greaterThan(0));
    if (request is http.AbortableMultipartRequest) {
      expect(request.url.path, '/v1/audio/transcriptions');
      expect(request.fields, {
        'model': 'fixture-speech',
        'response_format': 'json',
      });
      expect(request.files.single.filename, 'recording.wav');
      expect(reserved, _voicePrice);
      requests.add('voice');
      return _answer({'text': 'Review the sample outline.'});
    }
    expect(request.url.path, '/v1/chat/completions');
    final raw = (request as http.Request).body;
    final body = jsonDecode(raw) as Map;
    final messages = body['messages'] as List;
    final content = (messages[1] as Map)['content'];
    expect(raw, isNot(contains('private-parent-id')));
    expect(raw, isNot(contains('private-meal-id')));
    expect(raw, isNot(contains('Private meal label')));
    expect(raw, isNot(contains('private-estimate-')));
    expect(raw, isNot(contains('Europe/London')));
    expect(raw, isNot(contains(_syntheticKey)));
    if (content is List) {
      final fields = jsonDecode((content[0] as Map)['text'] as String) as Map;
      expect(fields.keys, ['requestId']);
      expect(
        ((content[1] as Map)['image_url'] as Map)['url'],
        startsWith('data:image/png;base64,'),
      );
      requests.add('photo');
      return _completion(
        {
          'version': 1,
          'requestId': fields['requestId'],
          'candidates': [
            {'label': 'Rice', 'grams': null},
          ],
        },
        usage: (3250, 80),
      );
    }
    final fields = jsonDecode(content as String) as Map;
    if (fields.containsKey('requestId')) {
      requests.add('task');
      expect(fields.keys, ['requestId', 'title']);
      return _completion(
        {
          'requestId': fields['requestId'],
          'steps': ['List key sections'],
        },
        usage: (600, 120),
      );
    }
    requests.add('estimate');
    estimateWireId = fields['captureId'] as String;
    expect(estimateWireId, matches(r'^[A-Za-z0-9_-]{22}$'));
    expect(fields['sourceRevision'], 0);
    expect(fields['contextRevision'], 0);
    expect(fields.keys, [
      'captureId',
      'sourceRevision',
      'contextRevision',
      'title',
    ]);
    final instructions = (messages[0] as Map)['content'] as String;
    estimateLimit = body['max_completion_tokens'] as int;
    requestedRange = instructions.contains('lowerMinutes');
    estimateQuote = reserved;
    final response = _completion({
      'captureId': fields['captureId'],
      'sourceRevision': fields['sourceRevision'],
      'contextRevision': fields['contextRevision'],
      'minutes': 40,
      if (requestedRange!) 'range': {'lowerMinutes': 30, 'upperMinutes': 50},
    }, usage: omitEstimateUsage ? null : (200, 45));
    return onEstimate == null
        ? response
        : onEstimate!(request as http.AbortableRequest, response);
  }
}

http.StreamedResponse _completion(
  Map<String, Object?> contents, {
  required (int, int)? usage,
}) => _answer({
  'choices': [
    {
      'message': {'content': jsonEncode(contents)},
    },
  ],
  if (usage != null)
    'usage': {'prompt_tokens': usage.$1, 'completion_tokens': usage.$2},
});

http.StreamedResponse _answer(Map<String, Object?> value) =>
    http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(value))),
      200,
      headers: {'content-type': 'application/json'},
    );
