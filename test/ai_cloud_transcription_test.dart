import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:easy/ai/ai_budget.dart';
import 'package:easy/ai/ai_runtime.dart';
import 'package:easy/ai/ai_settings_page.dart';
import 'package:easy/ai/provider/voice_transcription.dart';
import 'package:easy/capture/capture_archive.dart';
import 'package:easy/capture/capture_interpreter.dart';
import 'package:easy/capture/capture_review_sheet.dart';
import 'package:easy/capture/voice_samples.dart';
import 'package:easy/storage/attachment_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'recording review keeps local and explicitly approved API actions',
    (tester) async {
      final fixture = _Fixture();
      final runtime = await fixture.open(_unexpected);
      late AiVoiceTranscriptionPreview preview;
      await fixture.transcribe(
        runtime,
        authorize: (value) async {
          preview = value;
          return false;
        },
      );
      var approved = 0;
      final draft = CaptureArchiveEntry(
        id: 'voice-draft',
        text: '',
        capturedAt: fixture.now,
        audio: AttachmentRef(
          id: 'a' * 64,
          format: AttachmentFormat.wav,
          byteLength: fixture.wave.length,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CaptureReviewSheet(
              initialText: '',
              drafts: [draft],
              initialDraft: draft,
              onReview: ({draftId, required text}) async =>
                  fail('Transcription should not auto-review.'),
              onApply: (_, _, _) async =>
                  fail('Transcription should not create records.'),
              onTranscribe: (_) async =>
                  fail('Cloud action must not dispatch the local transcriber.'),
              onCloudTranscribe: (context, draft) async {
                if (!await showAiCloudTranscriptionDialog(context, preview)) {
                  return (draft: null, message: null);
                }
                approved++;
                return (
                  draft: draft.revised('Pick up the parcel.'),
                  message: null,
                );
              },
            ),
          ),
        ),
      );
      final cloud = find.text('Transcribe with API');
      expect(find.text('Transcribe locally'), findsOneWidget);
      expect(cloud, findsOneWidget);
      await tester.tap(cloud);
      await tester.pumpAndSettle();
      expect(find.text('Send this recording?'), findsOneWidget);
      expect(find.text('speech-test'), findsOneWidget);
      expect(approved, 0);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(approved, 0);

      await tester.tap(cloud);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send recording'));
      await tester.pumpAndSettle();
      expect(approved, 1);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'Pick up the parcel.',
      );
      expect(find.text('Add 1 item'), findsNothing);
    },
  );

  test(
    'audio approval precedes a single bounded, durably reserved upload',
    () async {
      final fixture = _Fixture();
      var sent = 0;
      final runtime = await fixture.open((request) async {
        sent++;
        expect(request, isA<http.AbortableMultipartRequest>());
        expect(
          request.url,
          Uri.parse('https://speech.test/team/v1/audio/transcriptions'),
        );
        expect(request.method, 'POST');
        expect(request.followRedirects, isFalse);
        expect(request.maxRedirects, 0);
        expect(request.headers['authorization'], 'Bearer $_key');
        final multipart = request as http.AbortableMultipartRequest;
        expect(multipart.fields, {
          'model': 'speech-test',
          'response_format': 'json',
        });
        final file = multipart.files.single;
        expect(file.field, 'file');
        expect(file.filename, 'recording.wav');
        expect(file.contentType.mimeType, 'audio/wav');
        expect(file.length, fixture.wave.length);
        expect(fixture.ledger.report().reservedMicros, _charge);
        final body = await request.finalize().toBytes();
        final envelope = latin1.decode(body);
        expect(envelope, isNot(contains('Synthetic private capture text')));
        expect(envelope, isNot(contains('voice-draft')));
        final start = envelope.indexOf('RIFF');
        expect(start, greaterThan(0));
        expect(body.sublist(start, start + file.length), fixture.wave);
        return _reply({
          'text': '  Pick up the parcel.  ',
          'usage': {'prompt_tokens': 0, 'completion_tokens': 0},
        });
      });

      final declined = await fixture.transcribe(
        runtime,
        authorize: (review) async {
          expect(review.endpoint.path, '/team/v1/audio/transcriptions');
          expect(review.model, 'speech-test');
          expect(review.duration, const Duration(seconds: 1));
          expect(review.reserveMicros, _charge);
          expect(fixture.ledger.report().reservedMicros, 0);
          return false;
        },
      );
      expect(declined.status, AiRunStatus.declined);
      expect(sent, 0);

      final accepted = await fixture.transcribe(runtime);
      expect(fixture.transportErrors, isEmpty);
      expect(accepted.value, 'Pick up the parcel.');
      expect(accepted.status, AiRunStatus.ready);
      expect(sent, 1);
      expect(
        fixture.ledger.reservations.single.usageBasis,
        AiUsageBasis.reservedMaximum,
      );
      expect(fixture.ledger.report().chargedMicros, _charge);
      expect(fixture.state!.value, isNot(contains(_key)));
      expect(fixture.state!.value, isNot(contains('Pick up the parcel.')));
      expect(
        fixture.state!.value,
        isNot(contains('Synthetic private capture text')),
      );

      final reopened = await fixture.reopen(_unexpected);
      final capped = await fixture.transcribe(
        reopened,
        authorize: (_) {
          fail('An exhausted allowance must block before consent.');
        },
      );
      expect(capped.status, AiRunStatus.blocked);
      expect(fixture.ledger.report().remainingMicros, 0);
    },
  );

  test(
    'invalid WAV, a stale approval or a missing key never uploads',
    () async {
      final fixture = _Fixture();
      final runtime = await fixture.open(_unexpected);
      final wrongLength = Uint8List.fromList(fixture.wave)..[40] = 1;
      final invalid = await fixture.transcribe(runtime, bytes: wrongLength);
      expect(invalid.status, AiRunStatus.blocked);
      expect(AiVoiceRecording.tryRead(wrongLength), isNull);
      expect(fixture.ledger.reservations, isEmpty);

      final stale = await fixture.transcribe(
        runtime,
        authorize: (_) async {
          fixture.revision = 2;
          return true;
        },
      );
      expect(stale.status, AiRunStatus.stale);
      expect(fixture.ledger.reservations, isEmpty);
      fixture.revision = 1;
      await runtime.deleteApiKey();
      final missing = await fixture.transcribe(
        runtime,
        authorize: (_) {
          fail('A missing key must block before approval.');
        },
      );
      expect(missing.status, AiRunStatus.blocked);
      expect(fixture.ledger.reservations, isEmpty);
    },
  );

  test('a backgrounded upload keeps its charge and yields no draft', () async {
    final fixture = _Fixture();
    final started = Completer<http.AbortableMultipartRequest>();
    final pending = Completer<http.StreamedResponse>();
    final runtime = await fixture.open((request) {
      started.complete(request as http.AbortableMultipartRequest);
      return pending.future;
    });
    final run = fixture.transcribe(runtime);
    final request = await started.future.timeout(const Duration(seconds: 2));
    runtime.setForeground(false);
    await request.abortTrigger!.timeout(const Duration(seconds: 2));
    final result = await run;
    pending.complete(_reply({'text': 'This reply is too late.'}));
    expect(result.status, AiRunStatus.declined);
    expect(result.value, isNull);
    expect(fixture.ledger.report().chargedMicros, _charge);
    expect(fixture.ledger.report().reservedMicros, 0);
  });

  test(
    'a redirect stops the upload path without another provider call',
    () async {
      final fixture = _Fixture();
      var sends = 0;
      final runtime = await fixture.open((request) async {
        sends++;
        expect(request.followRedirects, false);
        return http.StreamedResponse(
          Stream.value(const []),
          307,
          headers: {'location': 'https://elsewhere.test/api'},
        );
      });
      expect((await fixture.transcribe(runtime)).status, AiRunStatus.blocked);
      expect(sends, 1);
      expect(fixture.ledger.report().chargedMicros, _charge);
    },
  );

  test(
    'a changed draft discards an on-wire transcript and settles usage',
    () async {
      final fixture = _Fixture();
      final started = Completer<void>();
      final finish = Completer<http.StreamedResponse>();
      final runtime = await fixture.open((_) {
        started.complete();
        return finish.future;
      });
      final pending = fixture.transcribe(runtime);
      await started.future.timeout(const Duration(seconds: 2));
      fixture.revision = 2;
      finish.complete(_reply({'text': 'This response is out of date.'}));
      final result = await pending;
      expect(result.status, AiRunStatus.stale);
      expect(result.value, isNull);
      expect(fixture.ledger.report().chargedMicros, _charge);
      expect(fixture.ledger.report().reservedMicros, 0);
    },
  );

  test('fixed GBP reservations cannot be settled as token-priced work', () {
    final ledger = AiBudgetLedger(monthlyCapMicros: _charge, currency: 'GBP');
    final decision = ledger.reserve(
      const AiBudgetRequest.fixedGbp(id: 'voice', maximumMicros: _charge),
    );
    expect(decision.approved, isTrue);
    ledger.settle(
      'voice',
      actual: const AiTokenUsage(inputTokens: 0, outputTokens: 0),
    );
    final fresh = AiBudgetLedger.decode(ledger.encode());
    expect(fresh.report().chargedMicros, _charge);
    expect(fresh.report().unknownUsageCalls, 1);
    expect(fresh.reservations.single.request.fixedGbpMicros, _charge);
    final usd = AiBudgetLedger(monthlyCapMicros: _charge, currency: 'USD');
    expect(
      usd.reserve(decision.reservation!.request).denial,
      AiBudgetDenial.currencyMismatch,
    );
  });
}

const _charge = 210000;
const _key = 'synthetic-audio-key';

class _Fixture {
  final now = DateTime.utc(2026, 6, 15, 12);
  final vault = AiSessionCredentialVault();
  final wave = (VoiceSamples()..add(Uint8List(VoiceSamples.bytesPerSecond)))
      .toWav();
  AiStoredState? state;
  final transportErrors = <Object>[];
  var revision = 1;

  Future<AiRuntime> open(
    Future<http.StreamedResponse> Function(http.BaseRequest) send,
  ) async {
    final runtime = await reopen(send);
    expect(
      await runtime.saveSettings(
        const AiRuntimeSettings(
          route: AiRoute.api,
          apiBaseUrl: 'https://speech.test/team/v1/',
          apiModel: 'chat-test',
          monthlyCapMicros: _charge,
          inputMicrosPerMillion: 1000000,
          outputMicrosPerMillion: 1000000,
          allowCloudTranscription: true,
          cloudTranscriptionModel: 'speech-test',
          cloudTranscriptionMaxMicros: _charge,
        ),
        apiKey: _key,
      ),
      AiSettingsSaveStatus.saved,
    );
    return runtime;
  }

  Future<AiRuntime> reopen(
    Future<http.StreamedResponse> Function(http.BaseRequest) send,
  ) async {
    final runtime = AiRuntime(
      read: () async => state,
      compareAndSwap: (expected, value) async {
        if ((state?.revision ?? 0) != expected) return null;
        state = AiStoredState(revision: expected + 1, value: value);
        return expected + 1;
      },
      vault: vault,
      transport: _Transport((request) async {
        try {
          return await send(request);
        } catch (error) {
          transportErrors.add(error);
          rethrow;
        }
      }),
      clock: () => now,
    );
    addTearDown(runtime.dispose);
    expect(await runtime.load(), isTrue);
    return runtime;
  }

  AiBudgetLedger get ledger => AiBudgetLedger.decode(
    jsonEncode((jsonDecode(state!.value) as Map)['budget']),
    clock: () => now,
  );

  Future<AiRuntimeOutcome<String>> transcribe(
    AiRuntime runtime, {
    Uint8List? bytes,
    Future<bool> Function(AiVoiceTranscriptionPreview)? authorize,
  }) => runtime.runVoiceTranscription(
    source: CaptureInput(
      id: 'voice-draft',
      revision: 1,
      text: 'Synthetic private capture text',
      context: CaptureContext(anchor: now),
    ),
    wave: bytes ?? wave,
    currentRevision: (_) => (sourceRevision: revision, contextRevision: 0),
    authorize: authorize ?? (_) async => true,
  );
}

class _Transport extends http.BaseClient {
  _Transport(this.respond);

  final Future<http.StreamedResponse> Function(http.BaseRequest) respond;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      respond(request);
}

Future<http.StreamedResponse> _unexpected(http.BaseRequest request) async =>
    fail('Unexpected provider request to ${request.url}.');

http.StreamedResponse _reply(Map<String, Object?> data) =>
    http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(data))),
      200,
      headers: {'content-type': 'application/json'},
    );
