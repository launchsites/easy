@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:easy/ai/ai_device_state.dart';
import 'package:easy/ai/ai_runtime.dart';
import 'package:easy/ai/vision/vision_image.dart';
import 'package:easy/capture/capture_interpreter.dart';
import 'package:easy/capture/voice_samples.dart';
import 'package:easy/storage/attachment_store.dart';
import 'package:easy/storage/src/open_attachment_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:web/web.dart' as web;

const _gateway = String.fromEnvironment('EASY_TEST_BROWSER_MEDIA_GATEWAY');
const _token = 'synthetic-gateway-media-token';
const _marker = 'Private-original-photo-metadata';
const _voiceCeiling = 210000;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'browser derivative strips original metadata and bounds the frame',
    () async {
      final store = await _openStore('bounded-frame');
      final original = await _photo();
      final ref = await store.putBytes(original, kind: AttachmentKind.photo);
      final persisted = await store.read(ref.id);
      final derivative = await prepareAiVisionImage(persisted.bytes);
      expect(derivative.width, AiVisionImage.maxEdge);
      expect(derivative.height, AiVisionImage.maxEdge ~/ 2);
      expect(
        derivative.bytes.length,
        lessThanOrEqualTo(AiVisionImage.maxBytes),
      );
      expect(latin1.decode(derivative.bytes), isNot(contains(_marker)));
      expect(
        latin1.decode((await store.read(ref.id)).bytes),
        contains(_marker),
      );
    },
  );

  test(
    'oversized browser declaration is rejected before decoding and stays local',
    () async {
      final store = await _openStore('oversized-declaration');
      final bytes = base64.decode(_smallPng);
      final header = ByteData.sublistView(bytes);
      header.setUint32(16, 7500);
      header.setUint32(20, 7500);
      header.setUint32(29, _crc32(bytes.sublist(12, 29)));
      final added = await store.putBytes(bytes, kind: AttachmentKind.photo);
      final original = await store.read(added.id);
      await expectLater(
        prepareAiVisionImage(original.bytes),
        throwsA(
          isA<AiVisionImageException>().having(
            (error) => error.reason,
            'reason',
            AiVisionImageFailure.sourceTooLarge,
          ),
        ),
      );
      expect((await store.read(added.id)).bytes, bytes);
    },
  );

  test('browser JPEG decoder keeps the saved aspect ratio', () async {
    final canvas =
        web.document.createElement('canvas') as web.HTMLCanvasElement;
    canvas.width = 30;
    canvas.height = 15;
    final context = canvas.getContext('2d') as web.CanvasRenderingContext2D;
    context.fillStyle = '#ab442e'.toJS;
    context.fillRect(0, 0, 30, 15);
    final jpeg = Completer<web.Blob?>();
    canvas.toBlob(
      ((web.Blob? result) => jpeg.complete(result)).toJS,
      'image/jpeg',
    );
    final file = (await jpeg.future)!;
    final original = (await file.arrayBuffer().toDart).toDart.asUint8List();
    final store = await _openStore('jpeg');
    final ref = await store.putBytes(original, kind: AttachmentKind.photo);
    expect(ref.format, AttachmentFormat.jpeg);
    final derivative = await prepareAiVisionImage(
      (await store.read(ref.id)).bytes,
    );
    expect((derivative.width, derivative.height), (30, 15));
    expect(derivative.dataUrl, startsWith('data:image/png;base64,'));
  });

  test(
    'Chrome reviews a saved photo derivative and WAV over TLS and settles once per upload',
    () async {
      final priorPreferences = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(
        () => SharedPreferencesAsyncPlatform.instance = priorPreferences,
      );
      final attachments = await _openStore('gateway-fixtures');
      final device = await AiDeviceState.open(
        preferences: SharedPreferencesAsync(),
      );
      addTearDown(device.close);
      final runtime = AiRuntime(
        read: device.read,
        compareAndSwap: device.compareAndSwap,
        mediaAttachmentsAvailable: platformMediaAttachmentsAvailable,
      );
      addTearDown(runtime.dispose);
      expect(runtime.host, AiRuntimeHost.browser);
      expect(runtime.persistentVault, isFalse);
      expect(runtime.supportsMedia, isTrue);
      expect(
        await runtime.saveSettings(_settings(), apiKey: _token),
        AiSettingsSaveStatus.saved,
      );

      final original = await _photo();
      final photo = await attachments.putBytes(
        original,
        kind: AttachmentKind.photo,
      );
      final derivative = await prepareAiVisionImage(
        (await attachments.read(photo.id)).bytes,
      );
      Future<AiRuntimeOutcome<MealVisionReview>> photoReview(
        bool approve,
      ) => runtime.runMealVision(
        source: _source('private-meal-id', 'Private meal name'),
        image: derivative,
        currentRevision: _live,
        authorize: (preview) async {
          expect(preview.endpoint.toString(), '$_gateway/v1/chat/completions');
          expect(preview.model, 'fixture-vision');
          expect(preview.image.digest, derivative.digest);
          expect(preview.reserveMicros, 8704);
          expect(latin1.decode(preview.image.bytes), isNot(contains(_marker)));
          return approve;
        },
      );
      expect((await photoReview(false)).status, AiRunStatus.declined);
      expect(runtime.budget.committedMicros, 0);
      final photoResult = await photoReview(true);
      expect(
        photoResult.status,
        AiRunStatus.ready,
        reason: photoResult.message,
      );
      expect(photoResult.value!.requiresReview, isTrue);
      expect(photoResult.value!.candidates.single.label, 'Rice');
      expect(runtime.budget.chargedMicros, 363);
      expect((await attachments.read(photo.id)).bytes, original);

      final signal = Uint8List(VoiceSamples.bytesPerSecond)..[0] = 42;
      final wave = (VoiceSamples()..add(signal)).toWav();
      final audio = await attachments.putBytes(
        wave,
        kind: AttachmentKind.audio,
      );
      final stored = await attachments.read(audio.id);
      Future<AiRuntimeOutcome<String>> transcribe(bool approve, String model) =>
          runtime.runVoiceTranscription(
            source: _source('private-voice-id', 'Private voice draft title'),
            wave: stored.bytes,
            currentRevision: _live,
            authorize: (preview) async {
              expect(
                preview.endpoint.toString(),
                '$_gateway/v1/audio/transcriptions',
              );
              expect(preview.model, model);
              expect(preview.duration, const Duration(seconds: 1));
              expect(preview.reserveMicros, _voiceCeiling);
              return approve;
            },
          );
      expect(
        (await transcribe(false, 'fixture-speech')).status,
        AiRunStatus.declined,
      );
      expect(runtime.budget.committedMicros, 363);
      final transcript = await transcribe(true, 'fixture-speech');
      expect(transcript.status, AiRunStatus.ready, reason: transcript.message);
      expect(transcript.value, 'Review the sample outline.');
      expect(runtime.budget.chargedMicros, 363 + _voiceCeiling);
      expect((await attachments.read(audio.id)).bytes, wave);

      expect(
        await runtime.saveSettings(_settings(slowVoice: true)),
        AiSettingsSaveStatus.saved,
      );
      final inFlight = transcribe(true, 'fixture-slow-speech');
      await _waitForSlowUpload();
      runtime.setForeground(false);
      final cancelled = await inFlight.timeout(const Duration(seconds: 3));
      expect(cancelled.status, AiRunStatus.declined);
      expect(cancelled.value, isNull);
      expect(runtime.budget.reservedMicros, 0);
      expect(runtime.budget.chargedMicros, 363 + 2 * _voiceCeiling);

      final reopened = AiRuntime(
        read: device.read,
        compareAndSwap: device.compareAndSwap,
        mediaAttachmentsAvailable: platformMediaAttachmentsAvailable,
      );
      addTearDown(reopened.dispose);
      expect(await reopened.load(), isTrue);
      expect(await reopened.hasApiKey(), isFalse);
      expect(reopened.budget.chargedMicros, 363 + 2 * _voiceCeiling);
      final durable = (await device.read())!.value;
      for (final secret in [
        _token,
        _marker,
        photo.id,
        audio.id,
        'Private meal name',
        'Private voice draft title',
      ]) {
        expect(durable, isNot(contains(secret)));
      }
    },
    skip: _gateway.isEmpty
        ? 'Run with the disposable browser media TLS fixture.'
        : null,
  );

  test(
    'Chrome sends temporary capture identity and restores exact local review',
    () async {
      AiStoredState? state;
      final runtime = AiRuntime(
        read: () async => state,
        compareAndSwap: (expected, value) async {
          if ((state?.revision ?? 0) != expected) return null;
          state = AiStoredState(revision: expected + 1, value: value);
          return expected + 1;
        },
      );
      addTearDown(runtime.dispose);
      expect(
        await runtime.saveSettings(
          const AiRuntimeSettings(
            route: AiRoute.api,
            apiBaseUrl: '$_gateway/v1',
            apiModel: 'fixture-capture',
            monthlyCapMicros: 40000000,
            inputMicrosPerMillion: 1000000,
            outputMicrosPerMillion: 1000000,
          ),
          apiKey: _token,
        ),
        AiSettingsSaveStatus.saved,
      );

      const id = 'stored-capture-fixture-984137';
      const text = 'Task: Draft the partner update';
      const revision = 84720131;
      const contextRevision = 93290493;
      const privateRecord = 'unapproved-selected-record';
      final context = CaptureContext(
        anchor: DateTime(2026, 12, 15),
        revision: contextRevision,
        timezone: 'Europe/London',
        categories: {'work': 'Work', 'private-category': 'Unapproved category'},
        selectedRecordId: privateRecord,
        records: const [
          CaptureRecordRef(
            id: privateRecord,
            title: 'Unapproved selected record',
            kind: CaptureIntentKind.task,
            revision: 17,
          ),
        ],
      );
      final input = CaptureInput(
        id: id,
        revision: revision,
        text: text,
        context: context,
      );
      final lookups = <String>[];
      var localRevision = revision;
      var approvals = 0;
      Future<AiRuntimeOutcome<CaptureReview>> review() => runtime.runCapture(
        input: input,
        currentRevision: (key) {
          lookups.add(key);
          return key == id
              ? (
                  sourceRevision: localRevision,
                  contextRevision: contextRevision,
                )
              : null;
        },
        authorize: (preview) async {
          approvals++;
          expect(preview.endpoint.toString(), '$_gateway/v1/chat/completions');
          expect(preview.fields['captureId'], matches(r'^[A-Za-z0-9_-]{22}$'));
          expect(preview.fields['sourceRevision'], 0);
          expect(preview.fields['contextRevision'], 0);
          expect(preview.fields['categoryIds'], {'work': 'Work'});
          expect(preview.fields['timezone'], isNull);
          return true;
        },
      );

      final outcome = await review();
      expect(outcome.status, AiRunStatus.ready, reason: outcome.message);
      expect(outcome.source, AiRoute.api);
      final accepted = outcome.value!;
      expect(accepted.input, same(input));
      expect(accepted.isCurrentFor(input), isTrue);
      expect(accepted.proposals.single.draft.category, 'work');
      expect(accepted.proposals.single.requiresSelection, isTrue);
      localRevision++;
      expect(
        accepted.isCurrentFor(
          CaptureInput(
            id: id,
            revision: localRevision,
            text: text,
            context: context,
          ),
        ),
        isFalse,
      );
      expect((await review()).status, AiRunStatus.stale);
      expect(lookups, isNotEmpty);
      expect(lookups, everyElement(id));
      expect(approvals, 1);
      expect(runtime.budget.chargedMicros, 3);
    },
    skip: _gateway.isEmpty
        ? 'Run with the disposable browser media TLS fixture.'
        : null,
  );
}

AiRuntimeSettings _settings({bool slowVoice = false}) => AiRuntimeSettings(
  route: AiRoute.api,
  apiBaseUrl: '$_gateway/v1',
  apiModel: 'fixture-vision',
  monthlyCapMicros: 40000000,
  inputMicrosPerMillion: 1000000,
  outputMicrosPerMillion: 1000000,
  allowMealVision: true,
  imageInputTokenCeiling: 2048,
  allowCloudTranscription: true,
  cloudTranscriptionModel: slowVoice ? 'fixture-slow-speech' : 'fixture-speech',
  cloudTranscriptionMaxMicros: _voiceCeiling,
);

CaptureInput _source(String id, String text) => CaptureInput(
  id: id,
  revision: 1,
  text: text,
  context: CaptureContext(anchor: DateTime.now()),
);

AiCaptureRevision _live(String _) => (sourceRevision: 1, contextRevision: 0);

Future<AttachmentStore> _openStore(String name) async {
  final store = await openBrowserAttachmentStore(
    databaseName:
        'easy.browser.media.$name.${DateTime.now().microsecondsSinceEpoch}',
    limits: const AttachmentLimits(),
  );
  addTearDown(store.close);
  return store;
}

Future<void> _waitForSlowUpload() async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < const Duration(seconds: 8)) {
    final response = await web.window
        .fetch('$_gateway/slow-upload'.toJS)
        .toDart;
    if ((await response.text().toDart).toDart == 'yes') return;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  fail('The synthetic gateway did not receive the approved delayed WAV.');
}

Future<Uint8List> _photo() async {
  final drawing = ui.PictureRecorder();
  final canvas = ui.Canvas(drawing);
  canvas.drawColor(const ui.Color(0xff3b7051), ui.BlendMode.src);
  canvas.drawCircle(
    const ui.Offset(640, 320),
    160,
    ui.Paint()..color = const ui.Color(0xffdbb78b),
  );
  final picture = drawing.endRecording();
  final image = await picture.toImage(1280, 640);
  try {
    final encoded = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    final bytes = encoded.buffer.asUint8List(
      encoded.offsetInBytes,
      encoded.lengthInBytes,
    );
    final chunk = Uint8List.fromList(
      ascii.encode('tEXtDescription\u0000$_marker'),
    );
    final length = ByteData(4)..setUint32(0, chunk.length - 4);
    final checksum = ByteData(4)..setUint32(0, _crc32(chunk));
    return (BytesBuilder()
          ..add(bytes.sublist(0, bytes.length - 12))
          ..add(length.buffer.asUint8List())
          ..add(chunk)
          ..add(checksum.buffer.asUint8List())
          ..add(bytes.sublist(bytes.length - 12)))
        .takeBytes();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

int _crc32(List<int> bytes) {
  var result = 0xffffffff;
  for (final byte in bytes) {
    result ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      result = (result >>> 1) ^ (result.isOdd ? 0xedb88320 : 0);
    }
  }
  return result ^ 0xffffffff;
}

const _smallPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aZ1sAAAAASUVORK5CYII=';
