import 'dart:typed_data';

import '../../capture/voice_samples.dart';

/// Exact, bounded WAV form produced by Easy. The fixed header allows only
/// samples and has no chunks where caller-supplied metadata could be stored.
class AiVoiceRecording {
  const AiVoiceRecording._(this.wave, this.duration);

  final Uint8List wave;
  final Duration duration;

  static AiVoiceRecording? tryRead(Uint8List input) {
    const headerLength = 44;
    final sampleBytes = input.length - headerLength;
    if (sampleBytes < VoiceSamples.minimumBytes ||
        sampleBytes > VoiceSamples.maximumBytes ||
        sampleBytes.isOdd) {
      return null;
    }
    final header = ByteData.sublistView(input);
    const le = Endian.little;
    if (header.getUint32(0) != 0x52494646 || // RIFF
        header.getUint32(4, le) != input.length - 8 ||
        header.getUint32(8) != 0x57415645 || // WAVE
        header.getUint32(12) != 0x666d7420 || // fmt
        header.getUint32(16, le) != 16 ||
        header.getUint16(20, le) != 1 ||
        header.getUint16(22, le) != 1 ||
        header.getUint32(24, le) != VoiceSamples.sampleRate ||
        header.getUint32(28, le) != VoiceSamples.bytesPerSecond ||
        header.getUint16(32, le) != 2 ||
        header.getUint16(34, le) != 16 ||
        header.getUint32(36) != 0x64617461 || // data
        header.getUint32(40, le) != sampleBytes) {
      return null;
    }
    return AiVoiceRecording._(
      Uint8List.fromList(input).asUnmodifiableView(),
      Duration(
        microseconds:
            sampleBytes *
            Duration.microsecondsPerSecond ~/
            VoiceSamples.bytesPerSecond,
      ),
    );
  }
}
