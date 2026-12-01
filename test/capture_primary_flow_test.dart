import 'dart:async';

import 'package:easy/capture/capture_archive.dart';
import 'package:easy/capture/capture_interpreter.dart';
import 'package:easy/capture/capture_review_sheet.dart';
import 'package:easy/storage/attachment_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _text = 'Task: Pick up the parcel';
final _day = DateTime(2026, 12, 1);
final _recording = CaptureArchiveEntry(
  id: 'voice-draft',
  text: '',
  capturedAt: _day,
  audio: AttachmentRef(
    id: 'a' * 64,
    format: AttachmentFormat.wav,
    byteLength: 8000,
  ),
);

CaptureReview _review(String text, {String? draftId}) => interpretCapture(
  CaptureInput(
    id: draftId ?? 'capture',
    revision: 1,
    text: text,
    context: CaptureContext(anchor: _day),
  ),
);

Future<void> _open(WidgetTester tester, CaptureReviewSheet sheet) async {
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: sheet)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('new voice capture transcribes and drafts items in place', (
    tester,
  ) async {
    final steps = <String>[];
    await _open(
      tester,
      CaptureReviewSheet(
        initialText: '',
        initialDraft: _recording,
        drafts: [_recording],
        autoProcessVoice: true,
        useAiByDefault: true,
        onReview: ({draftId, required text}) async => fail('AI is available.'),
        onApply: (_, _, _) async => fail('Adding items needs a user action.'),
        onCloudTranscribe: (_, draft) async {
          steps.add('transcribe');
          return (
            draft: draft.revised(_text, voiceTranscript: true),
            message: null,
          );
        },
        onAiReview: (_, {draftId, required text}) async {
          steps.add('review');
          expect(draftId, _recording.id);
          expect(text, _text);
          return (
            draft: null,
            review: _review(text, draftId: draftId),
            message: null,
          );
        },
      ),
    );
    expect(steps, ['transcribe', 'review']);
    expect(find.text('Pick up the parcel'), findsOneWidget);
    expect(find.text('Add 1 item'), findsOneWidget);
  });

  testWidgets('stopping local transcription skips review and cloud upload', (
    tester,
  ) async {
    final transcript = Completer<CaptureArchiveEntry>();
    final steps = <String>[];
    await _open(
      tester,
      CaptureReviewSheet(
        initialText: '',
        initialDraft: _recording,
        drafts: [_recording],
        autoProcessVoice: true,
        onReview: ({draftId, required text}) async {
          steps.add('review');
          return _review(text, draftId: draftId);
        },
        onApply: (_, _, _) async => fail('Adding items needs a user action.'),
        onTranscribe: (_) {
          steps.add('local');
          return transcript.future;
        },
        onCancelTranscription: () => steps.add('stop'),
        onCloudTranscribe: (_, _) async {
          steps.add('cloud');
          return (draft: null, message: null);
        },
      ),
    );
    expect(find.text('Transcribing…'), findsOneWidget);
    await tester.tap(find.text('Stop transcription'));
    transcript.complete(_recording.revised(_text, voiceTranscript: true));
    await tester.pumpAndSettle();
    expect(steps, ['local', 'stop']);
    expect(find.text(_text), findsOneWidget);
    expect(find.text('Add 1 item'), findsNothing);
  });

  testWidgets('text composer offers AI and a deliberate device-only path', (
    tester,
  ) async {
    var reviewed = false;
    await _open(
      tester,
      CaptureReviewSheet(
        initialText: _text,
        drafts: const [],
        useAiByDefault: true,
        onReview: ({draftId, required text}) async {
          reviewed = true;
          return _review(text);
        },
        onApply: (_, _, _) async => fail('Adding items needs a user action.'),
        onAiReview: (_, {draftId, required text}) async =>
            fail('Use the device.'),
      ),
    );
    expect(find.widgetWithText(FilledButton, 'Review with AI'), findsOneWidget);
    await tester.tap(find.text('Review on device'));
    await tester.pumpAndSettle();
    expect(reviewed, isTrue);
    expect(find.text('Add 1 item'), findsOneWidget);
  });
}
