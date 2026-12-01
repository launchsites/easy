import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../local_transcriber.dart'
    show LocalTranscriptionSetupException, parseWhisperOutput;
import '../voice_samples.dart';

bool get supported =>
    Platform.isLinux || Platform.isMacOS || Platform.isWindows;

const _maxModelBytes = 4 * 1024 * 1024 * 1024;
const _whisperWeightsMagic = 0x67676d6c;
const _workerLimit = Duration(minutes: 4);
const _shutdownLimit = Duration(seconds: 2);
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
  Transcriber({
    Future<Process> Function(String, List<String>, String)? startProcess,
  }) : _startProcess = startProcess ?? _startWhisper;

  final Future<Process> Function(String, List<String>, String) _startProcess;
  ({Completer<void> stop, Completer<void> cleaned})? _active;

  Future<String> transcribe(
    String executable,
    String model,
    Uint8List wave,
  ) async {
    if (!supported) {
      throw UnsupportedError('Local transcription is unavailable.');
    }
    if (_active != null) {
      throw StateError('Another recording is being transcribed.');
    }
    if (wave.length <= 44 || wave.length > VoiceSamples.maximumBytes + 44) {
      throw const FormatException('This recording exceeds the supported size.');
    }
    final active = (stop: Completer<void>(), cleaned: Completer<void>());
    _active = active;
    final stop = active.stop;
    Directory? scratch;
    Process? process;
    StreamSubscription<List<int>>? stdout;
    StreamSubscription<List<int>>? stderr;
    var exited = false;
    try {
      late final ({String executable, String model}) installation;
      try {
        installation = await _installation(executable, model);
      } on FormatException catch (error) {
        _checkStopped(stop);
        throw LocalTranscriptionSetupException(error.message);
      } on FileSystemException {
        _checkStopped(stop);
        throw const LocalTranscriptionSetupException(
          'The local transcription files could not be read.',
        );
      }
      _checkStopped(stop);
      scratch = await Directory.systemTemp.createTemp('easy-voice-');
      final audio = File.fromUri(scratch.uri.resolve('recording.wav'));
      await audio.writeAsBytes(wave, flush: true);
      final threads = await _threadCount();
      _checkStopped(stop);
      final prefix = scratch.uri.resolve('transcript').toFilePath();
      process = await _startProcess(installation.executable, [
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
      ], scratch.path);
      stdout = process.stdout.listen(null);
      stderr = process.stderr.listen(null);
      final drained = Future.wait([
        stdout.asFuture<void>(),
        stderr.asFuture<void>(),
      ]);
      drained.ignore();
      final exit = process.exitCode.then((code) {
        exited = true;
        return code;
      });
      final code = await Future.any<int?>([exit, stop.future.then((_) => null)])
          .timeout(_workerLimit, onTimeout: () => null);
      if (code == null && !exited) {
        _kill(process);
        await exit.timeout(_shutdownLimit, onTimeout: () => -1);
      }
      _checkStopped(stop);
      if (code != 0) {
        throw StateError(
          'The local runtime could not transcribe this recording.',
        );
      }
      await Future.any([drained, stop.future]).timeout(_shutdownLimit);
      _checkStopped(stop);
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
      _checkStopped(stop);
      return parseWhisperOutput(jsonDecode(utf8.decode(output)));
    } catch (_) {
      _checkStopped(stop);
      rethrow;
    } finally {
      try {
        if (process != null && !exited) _kill(process);
        await Future.wait<void>([
          if (stdout != null) stdout.cancel(),
          if (stderr != null) stderr.cancel(),
        ]).timeout(_shutdownLimit);
      } catch (_) {
        // Process and stream cleanup must not retain the active job.
      }
      try {
        if (scratch != null) await scratch.delete(recursive: true);
      } on FileSystemException {
        // Temporary directories can be removed by OS cleanup after a crash.
      } finally {
        _active = null;
        active.cleaned.complete();
      }
    }
  }

  void _checkStopped(Completer<void> stop) {
    if (stop.isCompleted) {
      throw StateError('Local transcription was stopped.');
    }
  }

  void cancel() {
    final stop = _active?.stop;
    if (stop != null && !stop.isCompleted) stop.complete();
  }

  Future<void> cancelAndWait() async {
    final cleaned = _active?.cleaned.future;
    cancel();
    if (cleaned != null) await cleaned;
  }

  void _kill(Process process) {
    process.kill(
      Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill,
    );
  }

  static Future<Process> _startWhisper(
    String executable,
    List<String> arguments,
    String workingDirectory,
  ) => Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    includeParentEnvironment: false,
    runInShell: false,
  );
}
