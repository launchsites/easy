import 'dart:convert';

import 'package:easy/ai/ai_budget.dart';
import 'package:easy/ai/ai_runtime.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'paid forecasts narrow investment when fewer than three daily requests fit',
    () async {
      final tight = await _runEstimate(spent: 19000000, adaptive: true);
      final ample = await _runEstimate(spent: 0, adaptive: true);
      final fixed = await _runEstimate(spent: 19000000, adaptive: false);

      expect(tight.outputLimit, 128);
      expect(tight.rangeRequested, isFalse);
      expect(tight.reservedMicros, lessThan(_fullRequestMicros));
      expect(tight.chargeMicros, tight.reservedMicros);
      expect(tight.duration, const Duration(minutes: 40));

      expect(ample.outputLimit, 512);
      expect(ample.rangeRequested, isTrue);
      expect(ample.reservedMicros, _fullRequestMicros);
      expect(ample.chargeMicros, ample.reservedMicros);
      expect(ample.duration, const Duration(minutes: 40));

      expect(fixed.outputLimit, 512);
      expect(fixed.rangeRequested, isFalse);
      expect(fixed.reservedMicros, _fullRequestMicros);
      expect(fixed.chargeMicros, fixed.reservedMicros);
    },
  );
}

const _fullRequestMicros = 51200;

Future<
  ({
    int outputLimit,
    bool rangeRequested,
    int reservedMicros,
    int chargeMicros,
    Duration duration,
  })
>
_runEstimate({required int spent, required bool adaptive}) async {
  final now = DateTime.utc(2026, 6, 15, 10);
  final settings = AiRuntimeSettings(
    route: AiRoute.api,
    apiBaseUrl: 'https://estimate.test/v1',
    apiModel: 'fixture-model',
    monthlyCapMicros: 40000000,
    inputMicrosPerMillion: 10000000,
    outputMicrosPerMillion: 20000000,
    maxInputTokens: 4096,
    maxOutputTokens: 512,
    allowEstimates: true,
    automaticEstimates: true,
    adaptiveEstimatePacing: adaptive,
  );
  final seed = AiBudgetLedger(
    monthlyCapMicros: settings.monthlyCapMicros,
    currency: 'GBP',
    clock: () => now,
  );
  if (spent > 0) {
    expect(
      seed
          .reserve(
            AiBudgetRequest.fixedGbp(id: 'earlier', maximumMicros: spent),
          )
          .approved,
      isTrue,
    );
    seed.settle('earlier');
  }
  var state = AiStoredState(
    revision: 1,
    value: jsonEncode({
      'version': 1,
      'settings': settings.toJson(),
      'budget': jsonDecode(seed.encode()),
    }),
  );
  AiBudgetLedger ledger() => AiBudgetLedger.decode(
    jsonEncode((jsonDecode(state.value) as Map)['budget']),
    clock: () => now,
  );
  final vault = AiSessionCredentialVault();
  await vault.write(settings.apiCredentialReference!, 'synthetic-key');
  late (int, bool, int) sent;
  final runtime = AiRuntime(
    read: () async => state,
    compareAndSwap: (expected, value) async {
      if (state.revision != expected) return null;
      state = AiStoredState(revision: expected + 1, value: value);
      return state.revision;
    },
    vault: vault,
    clock: () => now,
    transport: MockClient((request) async {
      final wire = jsonDecode(request.body) as Map<String, dynamic>;
      final messages = wire['messages'] as List;
      final fields =
          jsonDecode((messages[1] as Map)['content'] as String) as Map;
      final range = ((messages[0] as Map)['content'] as String).contains(
        'lowerMinutes',
      );
      sent = (
        wire['max_completion_tokens'] as int,
        range,
        ledger().report().reservedMicros,
      );
      expect(sent.$3, greaterThan(0));
      expect(fields.containsKey('sampleDurationsMinutes'), isFalse);
      expect(request.body, isNot(contains('private-record-id')));
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode({
                  'captureId': fields['captureId'],
                  'contextRevision': fields['contextRevision'],
                  'sourceRevision': fields['sourceRevision'],
                  'minutes': 40,
                  if (range) 'range': {'lowerMinutes': 30, 'upperMinutes': 50},
                }),
              },
            },
          ],
        }),
        200,
        headers: {'Content-Type': 'application/json'},
      );
    }),
  );
  addTearDown(runtime.dispose);
  final candidate = AiEnrichmentCandidate(
    taskId: 'private-record-id',
    title: 'Outline tomorrow’s project notes',
    sourceRevision: 1,
    contextRevision: 4,
    sampleDurationsMinutes: [40],
  );
  await runtime.load();
  final outcome = await runtime.runAutomaticEstimate(
    candidate: candidate,
    currentRevision: (_) => candidate.revision,
  );
  expect(outcome.status, AiRunStatus.ready);
  expect(outcome.value!.requiresReview, isTrue);
  expect(outcome.value!.details?.range != null, sent.$2);
  return (
    outputLimit: sent.$1,
    rangeRequested: sent.$2,
    reservedMicros: sent.$3,
    chargeMicros: ledger().report().chargedMicros - spent,
    duration: outcome.value!.duration,
  );
}
