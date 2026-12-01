import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy/capture/capture_review_sheet.dart';
import 'package:easy/capture/local_transcriber.dart';
import 'package:easy/capture/voice_samples.dart';
import 'package:easy/gym_session.dart';
import 'package:easy/main.dart';
import 'package:easy/mobile_home.dart';
import 'package:easy/storage/attachment_store.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workout_plan.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _speech =
    'For Work, I need to send the lead brief by tomorrow, and for Personal, '
    'schedule coffee with Riley tomorrow from 14:30 to 15:15.';
const _ambiguousSpeech =
    'For Personal, schedule coffee tomorrow around four, and for Work, '
    'I need to send the lead list by 03/04.';
const _voiceSettingsKey = 'easy.voice-transcription.v1';

void main() {
  testWidgets(
    'offline mixed voice review preserves an active workout and exact drafts',
    (tester) async {
      final sandbox = Directory.systemTemp.createTempSync('easy-voice-focus-');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      final previousPrefs = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(
        () => SharedPreferencesAsyncPlatform.instance = previousPrefs,
      );
      final previousRecorder = RecordPlatform.instance;
      final microphone = _FixtureMicrophone();
      RecordPlatform.instance = microphone;
      addTearDown(() => RecordPlatform.instance = previousRecorder);
      final previousHttp = HttpOverrides.current;
      final requests = _OfflineRequests();
      HttpOverrides.global = requests;
      addTearDown(() => HttpOverrides.global = previousHttp);
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (call) async {
        expect(call.method, 'getApplicationSupportDirectory');
        return sandbox.path;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      final worker = File('${sandbox.path}/fixture-whisper');
      final response = File('${sandbox.path}/fixture-response.json');
      final weights = File('${sandbox.path}/fixture-model.bin');
      weights.writeAsBytesSync([0x6c, 0x6d, 0x67, 0x67, 1]);
      final replacement = File('${sandbox.path}/replacement-model.bin');
      replacement.writeAsBytesSync([0x6c, 0x6d, 0x67, 0x67, 2]);
      worker.writeAsStringSync(r'''#!/bin/sh
set -eu
while [ "$#" -gt 0 ]; do
  case "$1" in
    --file) wave="$2"; shift ;;
    --model) model="$2"; shift ;;
    --output-file) output="$2"; shift ;;
  esac
  shift
done
test -s "$wave"
/bin/cat "${model%/*}/fixture-response.json" > "$output.json"
''');
      expect(Process.runSync('/bin/chmod', ['700', worker.path]).exitCode, 0);
      const picker = MethodChannel('plugins.flutter.io/file_selector');
      final selectedPaths = [
        worker.path,
        weights.path,
        replacement.path,
      ].iterator;
      messenger.setMockMethodCallHandler(picker, (call) async {
        expect(call.method, 'openFile');
        expect(selectedPaths.moveNext(), isTrue);
        return [selectedPaths.current];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(picker, null));
      void speech(String text) {
        response.writeAsStringSync(
          jsonEncode({
            'transcription': [
              {'text': text},
            ],
          }),
        );
      }

      speech(_speech);
      final prefs = SharedPreferencesAsync();
      await prefs.setString(
        'easy.workspace.v1',
        WorkspaceData(events: [], tasks: [], notes: []).encode(),
      );
      final workout = _workout();
      await prefs.setStringList('easy.gym-sessions.v1', [workout.encode()]);

      Future<WorkspaceRevision> persisted() async =>
          (await tester.runAsync(() async {
            final store = await openWorkspaceStore(
              preferences: prefs,
              databasePath: '${sandbox.path}/easy/workspace.sqlite3',
              readLegacy: () async => throw StateError('Expected saved data.'),
            );
            try {
              return await store.read();
            } finally {
              await store.close();
            }
          }))!;

      Future<void> bootWorkout() async {
        await tester.pumpWidget(const EasyApp());
        final home = find.byType(MobileHome);
        final loadError = find.text('Your workspace could not be opened.');
        await _waitFor(
          tester,
          () => home.evaluate().isNotEmpty || loadError.evaluate().isNotEmpty,
          // Reopening SQLite uses a real background isolate. Under hosted
          // parallel tests it can take longer than a widget transition.
          attempts: 1000,
        );
        expect(loadError, findsNothing);
        expect(home, findsOneWidget);
        await _tap(tester, find.text('Mode'));
        await _tap(tester, find.widgetWithText(MenuItemButton, 'Gym'));
        await _tap(tester, find.text('Resume'));
        expect(find.byType(GymSessionPage), findsOneWidget);
        await _waitFor(tester, () => requests.clients > 0);
      }

      Future<void> openReview() async {
        final capture = find.descendant(
          of: find.byTooltip('Capture workout or task'),
          matching: find.byType(FloatingActionButton),
        );
        await _waitFor(
          tester,
          () => capture.hitTestable().evaluate().isNotEmpty,
        );
        await _tap(tester, capture);
        expect(find.byType(CaptureReviewSheet), findsOneWidget);
      }

      Future<void> startRecording(Uint8List audio) async {
        await openReview();
        await _tap(tester, find.byTooltip('Record voice'));
        await _waitFor(tester, () => microphone.hasRecording);
        microphone.feed(audio);
        await tester.pump();
      }

      Future<void> setupTranscription(WorkspaceRevision beforeSetup) async {
        final setup = find.text('Set up local transcription');
        final settings = find.text('Voice transcription');
        final transcribe = find.text('Transcribe locally');
        expect(transcribe, findsNothing);
        expect(await prefs.getString(_voiceSettingsKey), isNull);
        await _tap(tester, setup, waitFor: settings);
        await _tap(tester, find.byTooltip('Back'), waitFor: setup);
        expect(await prefs.getString(_voiceSettingsKey), isNull);
        expect((await persisted()).revision, beforeSetup.revision);
        expect(find.text('Play recording'), findsOneWidget);

        await _tap(tester, setup, waitFor: settings);
        await _tap(tester, find.text('whisper.cpp executable'));
        await _tap(tester, find.text('Whisper model file'));
        await _tap(
          tester,
          find.widgetWithText(FilledButton, 'Save'),
          waitFor: transcribe,
        );
        expect(setup, findsNothing);
        expect(
          jsonDecode((await prefs.getString(_voiceSettingsKey))!),
          VoiceTranscriptionConfig(
            executable: worker.path,
            model: weights.path,
          ).toJson(),
        );
        final afterSetup = await persisted();
        expect(afterSetup.revision, beforeSetup.revision);
        expect(
          afterSetup.snapshot.workspaceJson,
          beforeSetup.snapshot.workspaceJson,
        );
        expect(requests.outbound, isEmpty);
      }

      Future<void> recoverTranscription(WorkspaceRevision original) async {
        final priorConfig = await prefs.getString(_voiceSettingsKey);
        await tester.runAsync(() => weights.rename('${weights.path}.moved'));
        final missing = find.text('Choose an existing Whisper model file.');
        final setup = find.text('Set up local transcription');
        final settings = find.text('Voice transcription');
        final save = find.widgetWithText(FilledButton, 'Save');
        final transcribe = find.text('Transcribe locally');
        await _tap(tester, transcribe, waitFor: missing);
        expect(transcribe, findsNothing);
        expect(find.text('Play recording'), findsOneWidget);

        await _tap(tester, setup, waitFor: settings);
        await _tap(tester, find.byTooltip('Back'), waitFor: setup);
        expect(missing, findsOneWidget);
        expect(await prefs.getString(_voiceSettingsKey), priorConfig);

        await _tap(tester, setup, waitFor: settings);
        await _tap(tester, save, waitFor: missing);
        expect(settings, findsOneWidget);
        expect(await prefs.getString(_voiceSettingsKey), priorConfig);
        await _tap(tester, find.text('Whisper model file'));
        await _tap(tester, save, waitFor: transcribe);
        expect(missing, findsNothing);
        expect(setup, findsNothing);
        expect(
          jsonDecode((await prefs.getString(_voiceSettingsKey))!),
          VoiceTranscriptionConfig(
            executable: worker.path,
            model: replacement.path,
          ).toJson(),
        );
        final recovered = await persisted();
        expect(recovered.revision, original.revision);
        expect(
          recovered.snapshot.workspaceJson,
          original.snapshot.workspaceJson,
        );
        expect(requests.outbound, isEmpty);
      }

      Future<void> saveAndTranscribe(
        String transcript, {
        bool setup = false,
      }) async {
        await _tap(
          tester,
          find.text('Stop and save'),
          waitFor: find.text(setup ? 'Set up local transcription' : transcript),
        );
        final sheet = tester.widget<CaptureReviewSheet>(
          find.byType(CaptureReviewSheet),
        );
        expect(sheet.onAiReview, isNull);
        expect(sheet.onCloudTranscribe, isNull);
        final revision = await persisted();
        final saved = WorkspaceData.decode(revision.snapshot.workspaceJson);
        expect(saved.captures.last.audio, isNotNull);
        if (setup) {
          expect(saved.captures.last.text, isEmpty);
          expect(saved.captures.last.voiceTranscript, isFalse);
          await setupTranscription(revision);
          await recoverTranscription(revision);
          await _tap(
            tester,
            find.text('Transcribe locally'),
            waitFor: find.text(transcript),
          );
        } else {
          expect(saved.captures.last.text, transcript);
          expect(saved.captures.last.voiceTranscript, isTrue);
        }
        await _waitFor(
          tester,
          () =>
              find.byKey(const ValueKey('apply-capture')).evaluate().isNotEmpty,
        );
      }

      await bootWorkout();
      final before = await persisted();
      final pulse = Uint8List.fromList(
        List.generate(8000, (index) => index % 239),
      );
      await startRecording(Uint8List(9000));
      await _tap(tester, find.text('Cancel'));
      expect(microphone.cancels, 1);
      expect((await persisted()).revision, before.revision);
      expect(find.byType(GymSessionPage), findsOneWidget);

      await startRecording(pulse);
      await saveAndTranscribe(_speech, setup: true);
      expect(find.text('send the lead brief'), findsOneWidget);
      expect(find.text('coffee with Riley'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Add 2 items'), findsOneWidget);
      await _tap(tester, find.byTooltip('Close capture review'));
      final paused = await persisted();
      final savedDraft = WorkspaceData.decode(paused.snapshot.workspaceJson);
      expect(savedDraft.tasks, isEmpty);
      expect(savedDraft.events, isEmpty);
      expect(savedDraft.captures.single.text, _speech);
      expect(savedDraft.captures.single.voiceTranscript, isTrue);
      expect(savedDraft.captures.single.applied, isFalse);
      expect(paused.snapshot.gymSessionJson.single, workout.encode());

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await bootWorkout();
      await openReview();
      await _tap(tester, find.text('Saved drafts'));
      await _tap(tester, find.text(_speech));
      await _tap(tester, find.widgetWithText(FilledButton, 'Review'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Add 2 items'));
      await _waitFor(
        tester,
        () => find.byType(CaptureReviewSheet).evaluate().isEmpty,
      );
      expect(find.byType(GymSessionPage), findsOneWidget);
      expect(
        tester
            .widget<MobileHome>(find.byType(MobileHome, skipOffstage: false))
            .mode,
        'gym',
      );

      speech(_ambiguousSpeech);
      await startRecording(Uint8List(8500));
      await saveAndTranscribe(_ambiguousSpeech);
      expect(
        find.textContaining('Use a named month or a full ISO date'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Add 0 items'),
            )
            .onPressed,
        isNull,
      );
      await _tap(tester, find.byTooltip('Close capture review'));
      expect(find.byType(GymSessionPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await bootWorkout();

      final reopened = await persisted();
      final data = WorkspaceData.decode(reopened.snapshot.workspaceJson);
      final capture = data.captures.first;
      final at = capture.capturedAt;
      final day = DateTime(at.year, at.month, at.day + 1);
      final task = data.tasks.single;
      expect(task.title, 'send the lead brief');
      expect(task.category, 'work');
      expect(task.date, day);
      expect(task.done, isFalse);
      final event = data.events.single;
      expect(event.title, 'coffee with Riley');
      expect(event.category, 'personal');
      expect(
        event.start.toLocal(),
        DateTime(day.year, day.month, day.day, 14, 30),
      );
      expect(
        event.end.toLocal(),
        DateTime(day.year, day.month, day.day, 15, 15),
      );
      expect(capture.text, _speech);
      expect(capture.audio?.id, savedDraft.captures.single.audio?.id);
      expect(capture.applied, isTrue);
      expect(capture.voiceTranscript, isTrue);
      expect(data.captures.last.text, _ambiguousSpeech);
      expect(data.captures.last.applied, isFalse);
      expect(data.captures.last.voiceTranscript, isTrue);
      expect(data.captures, hasLength(2));
      final recordings = await tester.runAsync(() async {
        final store = (await openAttachmentStore(
          directoryPath: '${sandbox.path}/easy/attachments',
        ))!;
        try {
          return [
            for (final draft in data.captures)
              (await store.read(draft.audio!.id)).bytes,
          ];
        } finally {
          await store.close();
        }
      });
      expect(recordings, [
        (VoiceSamples()..add(pulse)).toWav(),
        (VoiceSamples()..add(Uint8List(8500))).toWav(),
      ]);
      final durableWorkout = GymSession.decode(
        reopened.snapshot.gymSessionJson.single,
      );
      expect(durableWorkout.encode(), workout.encode());
      expect(durableWorkout.exercises.single.sets.first.reps, 6);
      expect(durableWorkout.exercises.single.sets.first.weightKg, 60);
      expect(durableWorkout.plannedExercise('bench')!.sets.first.reps, 8);
      expect(
        durableWorkout.progressFor('bench', setId: 'one'),
        GymProgress.done,
      );
      expect(
        durableWorkout.progressFor('bench', setId: 'two'),
        GymProgress.pending,
      );

      await openReview();
      await _tap(tester, find.text('Saved drafts'));
      await _tap(tester, find.text(_ambiguousSpeech));
      const manual = 'every Tuesday at 7 p.m.\nBoxing';
      await tester.enterText(
        find.descendant(
          of: find.byType(CaptureReviewSheet),
          matching: find.byType(TextField),
        ),
        manual,
      );
      await _tap(
        tester,
        find.widgetWithText(FilledButton, 'Review'),
        waitFor: find.textContaining('Needs title'),
      );
      final edited = WorkspaceData.decode(
        (await persisted()).snapshot.workspaceJson,
      );
      expect(edited.captures.last.text, manual);
      expect(edited.captures.last.voiceTranscript, isFalse);
      expect(edited.captures.last.audio?.id, data.captures.last.audio?.id);
      expect(edited.events.single.id, event.id);
      await _tap(tester, find.byTooltip('Close capture review'));

      await tester.pumpWidget(const SizedBox());
      // The device AI ledger may still be finishing its bounded startup read.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(requests.outbound, isEmpty);
      expect(tester.takeException(), isNull);
    },
    skip: !Platform.isLinux && !Platform.isMacOS,
    variant: TargetPlatformVariant({TargetPlatform.linux}),
  );
}

GymSession _workout() {
  final start = DateTime.now().subtract(const Duration(minutes: 10));
  final plan = WorkoutPlan(
    id: 'voice-workout',
    name: 'Strength session',
    schedule: WorkoutSchedule(kind: WorkoutScheduleKind.once, startDate: start),
    exercises: [
      WorkoutExercise(
        id: 'bench',
        name: 'Bench press',
        kind: WorkoutExerciseKind.strength,
        sets: [
          for (final id in ['one', 'two'])
            WorkoutSet(id: id, weightKg: 50, reps: 8),
        ],
      ),
    ],
  );
  final initial = GymSession.start(plan: plan, now: start);
  return reviewGymWorkoutCapture(
    session: initial,
    originalText: 'I did bench press set 1 60 kg × 6',
    recordedAt: start.add(const Duration(minutes: 4)),
  ).draft!.apply(initial, entryId: 'actual-set', markExplicitCompletion: true)!;
}

Future<void> _tap(WidgetTester tester, Finder target, {Finder? waitFor}) async {
  await tester.ensureVisible(target);
  await tester.tap(target.hitTestable());
  if (waitFor == null) {
    await tester.pumpAndSettle();
  } else {
    await _waitFor(tester, () => waitFor.evaluate().isNotEmpty);
  }
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() ready, {
  int attempts = 200,
}) async {
  for (var step = 0; step < attempts && !ready(); step++) {
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(ready(), isTrue);
  await tester.pumpAndSettle();
}

class _FixtureMicrophone extends RecordPlatform {
  StreamController<Uint8List>? _recording;
  var cancels = 0;

  bool get hasRecording => _recording != null;

  void feed(Uint8List audio) => _recording!.add(audio);

  @override
  Future<void> create(String recorderId) async {}

  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async =>
      true;

  @override
  Future<bool> isRecording(String recorderId) async => hasRecording;

  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();

  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async {
    expect(config.encoder, AudioEncoder.pcm16bits);
    expect(config.sampleRate, 16000);
    expect(config.numChannels, 1);
    return (_recording = StreamController<Uint8List>()).stream;
  }

  @override
  Future<String?> stop(String recorderId) async {
    _release();
    return null;
  }

  @override
  Future<void> cancel(String recorderId) async {
    cancels++;
    _release();
  }

  @override
  Future<void> dispose(String recorderId) async => _release();

  void _release() {
    final recording = _recording;
    _recording = null;
    unawaited(recording?.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _OfflineRequests extends HttpOverrides {
  final outbound = <Uri>[];
  var clients = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    clients++;
    return _OfflineClient(outbound);
  }
}

class _OfflineClient implements HttpClient {
  const _OfflineClient(this.outbound);

  final List<Uri> outbound;

  @override
  set findProxy(String Function(Uri)? callback) {}

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    outbound.add(url);
    throw StateError('The offline capture sent an HTTP request.');
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
