import 'dart:async';
import 'dart:typed_data';

import 'package:record/record.dart';

import 'voice_samples.dart';

export 'voice_samples.dart';

/// A foreground-only microphone stream. Samples are accumulated under a fixed
/// size limit before a WAV file is handed to the attachment store.
abstract interface class VoiceRecorder {
  Future<bool> requestPermission();
  Future<Stream<Uint8List>> start();
  Future<void> stop();
  Future<void> cancel();
  Future<void> dispose();
}

class PlatformVoiceRecorder implements VoiceRecorder {
  final _recorder = AudioRecorder();

  @override
  Future<bool> requestPermission() => _recorder.hasPermission();

  @override
  Future<Stream<Uint8List>> start() => _recorder.startStream(
    const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: VoiceSamples.sampleRate,
      numChannels: 1,
      audioInterruption: AudioInterruptionMode.pause,
      audioRouteChange: AudioRouteChangeMode.pause,
    ),
  );

  @override
  Future<void> stop() async {
    await _recorder.stop();
  }

  @override
  Future<void> cancel() => _recorder.cancel();

  @override
  Future<void> dispose() => _recorder.dispose();
}
