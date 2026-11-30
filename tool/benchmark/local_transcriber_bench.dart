import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:easy/capture/capture_interpreter.dart';
import 'package:easy/capture/local_transcriber.dart';
import 'package:easy/capture/voice_samples.dart';

Future<void> main(List<String> args) async {
  if (args.length != 4) {
    stderr.writeln(
      'Usage: local_transcriber_bench WHISPER GGML SYNTHETIC_CLIPS_JSON OUTPUT_JSON',
    );
    exitCode = 2;
    return;
  }
  final config = VoiceTranscriptionConfig(executable: args[0], model: args[1]);
  final fixtures = jsonDecode(File(args[2]).readAsStringSync()) as List;
  final adapter = LocalTranscriber();
  final installation = Stopwatch()..start();
  await LocalTranscriber.checkInstallation(config);
  installation.stop();
  final evidence = <String, Object?>{
    'run_at_utc': DateTime.now().toUtc().toIso8601String(),
    'visible_cpus': Platform.numberOfProcessors,
    'install_check_ms': installation.elapsedMicroseconds / 1000,
  };

  final cancellation = Stopwatch()..start();
  final clip = VoiceSamples()..add(Uint8List(VoiceSamples.maximumBytes));
  final timer = Future<void>.delayed(
    const Duration(milliseconds: 300),
    adapter.cancel,
  );
  var cancelled = false;
  try {
    await adapter.transcribe(config, clip.toWav());
  } on StateError catch (error) {
    cancelled = error.message == 'Local transcription was stopped.';
    if (!cancelled) rethrow;
  } finally {
    await timer;
  }
  evidence['cancellation'] = {
    'requested_after_ms': 300,
    'finished_ms': cancellation.elapsedMicroseconds / 1000,
    'confirmed': cancelled,
  };
  if (!cancelled) {
    throw StateError('The live transcription did not report cancellation.');
  }

  final cases = <Map<String, Object?>>[];
  for (final raw in fixtures) {
    final fixture = raw as Map<String, dynamic>;
    final id = fixture['id'] as String;
    final wave = File(fixture['path'] as String).readAsBytesSync();
    final watch = Stopwatch()..start();
    String? transcript;
    try {
      transcript = await adapter.transcribe(config, wave);
    } on FormatException {
      // An unusable transcription produces no draft.
    }
    watch.stop();
    final review = transcript == null
        ? null
        : interpretCapture(
            CaptureInput(
              id: id,
              revision: 1,
              text: transcript,
              context: CaptureContext(
                anchor: DateTime(2026, 11, 24, 12),
                focusCategory: 'gym',
              ),
            ),
          );
    cases.add({
      'id': id,
      'ms': watch.elapsedMicroseconds / 1000,
      'audio_ms': fixture['audio_ms'],
      'audio_sha256': fixture['audio_sha256'],
      'transcript': transcript,
      'reviewable_kinds': [
        for (final proposal in review?.proposals ?? <CaptureProposal>[])
          if (proposal.isReady) proposal.draft.kind.name,
      ],
    });
  }
  evidence['cases'] = cases;
  File(args[3]).writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(evidence)}\n',
  );
}
