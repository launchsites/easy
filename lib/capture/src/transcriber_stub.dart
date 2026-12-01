import 'dart:typed_data';

const supported = false;

Future<void> checkInstallation(String executable, String model) =>
    Future.error(UnsupportedError('Local transcription is unavailable.'));

class Transcriber {
  Future<String> transcribe(String executable, String model, Uint8List wave) =>
      Future.error(UnsupportedError('Local transcription is unavailable.'));

  void cancel() {}

  Future<void> cancelAndWait() async {}
}
