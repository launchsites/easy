import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../local_transcriber.dart' show parseWhisperOutput;
import '../voice_samples.dart';

bool get supported =>
    Platform.isLinux || Platform.isMacOS || Platform.isWindows;

const _maxModelBytes = 4 * 1024 * 1024 * 1024;
const _whisperWeightsMagic = 0x67676d6c;
final _linuxCpuList = RegExp(
  r'^Cpus_allowed_list:[ \t]*([\d,-]+)$',
  multiLine: true,
);

Future<int> _threadCount() async {
  final ceiling = Platform.numberOfProcessors.clamp(1, 4);
  if (!Platform.isLinux || ceiling == 1) return ceiling;
  try {
    final status = await File('/proc/self/status').readAsString();
    final cpuList = _linuxCpuList.firstMatch(status)?.group(1);
    if (cpuList == null) return ceiling;
    var count = 0;
    for (final part in cpuList.split(',')) {
      final bounds = part.split('-');
      final start = int.tryParse(bounds.first);
      final end = int.tryParse(bounds.last);
      if (bounds.length > 2 || start == null || end == null || end < start) {
        return ceiling;
      }
      count += end - start + 1;
    }
    return count.clamp(1, ceiling);
  } on FileSystemException {
    return ceiling;
  }
}

Future<void> checkInstallation(String executable, String model) async {
  await _installation(executable, model);
}

Future<({String executable, String model})> _installation(
  String executable,
  String model,
) async {
  if (!supported) {
    throw UnsupportedError('Local transcription is unavailable.');
  }
  final tool = await _localFile(
    executable,
    'Choose an existing whisper.cpp executable.',
  );
  final weights = await _localFile(
    model,
    'Choose an existing Whisper model file.',
  );
  if (!Platform.isWindows && (await tool.stat()).mode & 0x49 == 0) {
    throw const FormatException('The whisper.cpp file is not executable.');
  }
  final handle = await weights.open();
  try {
    final length = await handle.length();
    if (length > _maxModelBytes) {
      throw const FormatException('Choose a model under 4 GB.');
    }
    final magic = await handle.read(4);
    if (length <= 4 ||
        magic.length != 4 ||
        ByteData.sublistView(magic).getUint32(0, Endian.little) !=
            _whisperWeightsMagic) {
      throw const FormatException('Choose a whisper.cpp GGML model file.');
    }
  } finally {
    await handle.close();
  }
  return (executable: tool.path, model: weights.path);
}

Future<File> _localFile(String path, String message) async {
  final file = File(path);
  if (!file.isAbsolute || !await file.exists()) {
    throw FormatException(message);
  }
  final resolved = File(await file.resolveSymbolicLinks());
  final stat = await resolved.stat();
  final ordinaryFile = Platform.isWindows || stat.mode & 0xf000 == 0x8000;
  if (stat.type != FileSystemEntityType.file || !ordinaryFile) {
    throw FormatException(message);
  }
  return resolved;
}

class Transcriber {
  var _running = false;
  var _generation = 0;
  Process? _process;

  Future<String> transcribe(
    String executable,
    String model,
    Uint8List wave,
  ) async {
    if (!supported) {
      throw UnsupportedError('Local transcription is unavailable.');
    }
    if (_running) throw StateError('Another recording is being transcribed.');
    if (wave.length <= 44 || wave.length > VoiceSamples.maximumBytes + 44) {
      throw const FormatException('This recording exceeds the supported size.');
    }
    _running = true;
    final generation = ++_generation;
    Directory? scratch;
    try {
      final installation = await _installation(executable, model);
      scratch = await Directory.systemTemp.createTemp('easy-voice-');
      final audio = File.fromUri(scratch.uri.resolve('recording.wav'));
      await audio.writeAsBytes(wave, flush: true);
      final threads = await _threadCount();
      _checkGeneration(generation);
      final prefix = scratch.uri.resolve('transcript').toFilePath();
      final process = await Process.start(
        installation.executable,
        [
          '--model',
          installation.model,
          '--file',
          audio.path,
          '--language',
          'auto',
          '--threads',
          threads.toString(),
          '--processors',
          '1',
          '--no-gpu',
          '--output-json',
          '--output-file',
          prefix,
          '--no-prints',
        ],
        workingDirectory: scratch.path,
        includeParentEnvironment: false,
        runInShell: false,
      );
      _process = process;
      if (generation != _generation) {
        _kill(process);
        await process.exitCode;
        _checkGeneration(generation);
      }
      final drained = Future.wait<void>([
        process.stdout.drain<void>(),
        process.stderr.drain<void>(),
      ]);
      final code = await process.exitCode.timeout(
        const Duration(minutes: 4),
        onTimeout: () async {
          _kill(process);
          await process.exitCode.timeout(
            const Duration(seconds: 2),
            onTimeout: () => -1,
          );
          return -1;
        },
      );
      await drained.timeout(const Duration(seconds: 2));
      _checkGeneration(generation);
      if (code != 0) {
        throw StateError(
          'The local runtime could not transcribe this recording.',
        );
      }
      final file = File('$prefix.json');
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await file.length() > 1024 * 1024) {
        throw const FormatException('Invalid local transcription output.');
      }
      final output = <int>[];
      await for (final bytes in file.openRead()) {
        if (output.length + bytes.length > 1024 * 1024) {
          throw const FormatException(
            'Local transcription output is too large.',
          );
        }
        output.addAll(bytes);
      }
      _checkGeneration(generation);
      return parseWhisperOutput(jsonDecode(utf8.decode(output)));
    } finally {
      final process = _process;
      if (process != null) _kill(process);
      _process = null;
      try {
        if (scratch != null) await scratch.delete(recursive: true);
      } on FileSystemException {
        // Temporary directories can be removed by OS cleanup after a crash.
      }
      _running = false;
    }
  }

  void _checkGeneration(int generation) {
    if (_generation != generation) {
      throw StateError('Local transcription was stopped.');
    }
  }

  void cancel() {
    _generation++;
    final process = _process;
    if (process != null) _kill(process);
  }

  void _kill(Process process) {
    process.kill(
      Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill,
    );
  }
}
