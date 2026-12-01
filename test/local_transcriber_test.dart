import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:easy/capture/local_transcriber.dart';
import 'package:easy/capture/src/transcriber_native.dart' as native;
import 'package:easy/capture/voice_recording.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('joins bounded Whisper segments into a reviewable transcript', () {
    expect(
      parseWhisperOutput({
        'result': {'language': 'en'},
        'transcription': [
          {'text': ' Reserve a study room '},
          {'text': ' '},
          {'text': 'tomorrow at ten.'},
        ],
      }),
      'Reserve a study room tomorrow at ten.',
    );
    expect(
      () => parseWhisperOutput({'transcription': []}),
      throwsFormatException,
    );
    expect(
      () => parseWhisperOutput({
        'transcription': [
          {'text': 'x' * 12001},
        ],
      }),
      throwsFormatException,
    );
    expect(
      () => parseWhisperOutput({
        'transcription': ['wrong'],
      }),
      throwsFormatException,
    );
  });

  test(
    'runs a local executable with file arguments and cleans scratch input',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'easy-whisper-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final tool = File.fromUri(directory.uri.resolve('trusted tool'));
      final model = File.fromUri(
        directory.uri.resolve('weights with spaces.bin'),
      );
      await model.writeAsBytes([0x6c, 0x6d, 0x67, 0x67, 1]);
      await tool.writeAsString(r'''#!/bin/sh
set -eu
while [ "$#" -gt 0 ]; do
  case "$1" in
    --file) wave="$2"; shift ;;
    --model) model="$2"; shift ;;
    --output-file) output="$2"; shift ;;
  esac
  shift
done
test -f "$wave"
test -f "$model"
printf '{"transcription":[{"text":" Review this first. "}]}\n' > "$output.json"
''');
      expect((await Process.run('/bin/chmod', ['700', tool.path])).exitCode, 0);
      final config = VoiceTranscriptionConfig(
        executable: tool.path,
        model: model.path,
      );
      await LocalTranscriber.checkInstallation(config);
      final samples = VoiceSamples()..add(Uint8List(7000));
      final transcript = await LocalTranscriber().transcribe(
        config,
        samples.toWav(),
      );
      expect(transcript, 'Review this first.');
    },
    skip: !Platform.isLinux && !Platform.isMacOS,
  );

  test(
    'detects a missing, nonexecutable or incorrect selection before recording',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'easy-voice-install-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final tool = File.fromUri(directory.uri.resolve('whisper-cli'));
      final model = File.fromUri(directory.uri.resolve('weights.bin'));
      final config = VoiceTranscriptionConfig(
        executable: tool.path,
        model: model.path,
      );

      Future<void> rejects(String message) => expectLater(
        LocalTranscriber.checkInstallation(config),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            message,
          ),
        ),
      );

      await rejects('Choose an existing whisper.cpp executable.');
      await tool.writeAsString('#!/bin/sh\nexit 99\n');
      await rejects('Choose an existing Whisper model file.');
      await model.writeAsString('<html>Download failed</html>');
      expect((await Process.run('/bin/chmod', ['600', tool.path])).exitCode, 0);
      await rejects('The whisper.cpp file is not executable.');
      expect((await Process.run('/bin/chmod', ['700', tool.path])).exitCode, 0);
      await rejects('Choose a whisper.cpp GGML model file.');
      await model.writeAsBytes([0x6c, 0x6d, 0x67, 0x67, 1]);
      await LocalTranscriber.checkInstallation(config);
      final handle = await model.open(mode: FileMode.append);
      await handle.truncate(4 * 1024 * 1024 * 1024 + 1);
      await handle.close();
      await rejects('Choose a model under 4 GB.');
    },
    skip: !Platform.isLinux && !Platform.isMacOS,
  );

  for (final duringStartup in [true, false]) {
    test(
      'cancellation releases scratch and pipes '
      '${duringStartup ? 'while launch is pending' : 'during output drain'}',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'easy-voice-shutdown-test-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final model = File.fromUri(directory.uri.resolve('weights.bin'));
        await model.writeAsBytes([0x6c, 0x6d, 0x67, 0x67, 1]);
        final wave = (VoiceSamples()..add(Uint8List(7000))).toWav();
        final spawned = Completer<String>();
        final handle = Completer<Process>();
        final process = _StalledProcess();
        addTearDown(process.release);
        var starts = 0;
        final transcriber = native.Transcriber(
          startProcess: (tool, arguments, scratch) async {
            if (++starts == 1) {
              spawned.complete(scratch);
              return handle.future;
            }
            final prefix = arguments[arguments.indexOf('--output-file') + 1];
            await File(
              '$prefix.json',
            ).writeAsString('{"transcription":[{"text":"A new recording"}]}');
            return _StalledProcess()..release();
          },
        );

        Future<String> run() =>
            transcriber.transcribe('/bin/sh', model.path, wave);
        final stopped = expectLater(
          run(),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'Local transcription was stopped.',
            ),
          ),
        );
        final scratch = await spawned.future;
        if (!duringStartup) {
          handle.complete(process);
          await process.listening.future;
          process.exit.complete(0);
          await Future<void>.delayed(Duration.zero);
        }
        var cleaned = false;
        final joined = transcriber.cancelAndWait().then((_) => cleaned = true);
        transcriber.cancel();
        if (duringStartup) {
          await Future<void>.delayed(Duration.zero);
          expect(cleaned, isFalse);
          handle.complete(process);
        }
        await joined.timeout(
          duringStartup
              ? const Duration(seconds: 4)
              : const Duration(seconds: 1),
        );
        expect(process.killCalls, duringStartup ? greaterThan(0) : 0);
        expect(process.hasListeners, isFalse);
        expect(await Directory(scratch).exists(), isFalse);
        await stopped;
        expect(await run(), 'A new recording');
      },
      skip: !Platform.isLinux && !Platform.isMacOS,
    );
  }
}

class _StalledProcess implements Process {
  final listening = Completer<void>();
  final exit = Completer<int>();
  final _out = StreamController<List<int>>();
  late final _err = StreamController<List<int>>(onListen: listening.complete);
  var killCalls = 0;

  @override
  Future<int> get exitCode => exit.future;

  @override
  Stream<List<int>> get stdout => _out.stream;

  @override
  Stream<List<int>> get stderr => _err.stream;

  bool get hasListeners => _out.hasListener || _err.hasListener;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCalls++;
    return false;
  }

  void release() {
    if (!exit.isCompleted) exit.complete(0);
    unawaited(_out.close());
    unawaited(_err.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
