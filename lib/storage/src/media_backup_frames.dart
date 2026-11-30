import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'media_backup_contracts.dart';
import 'media_frame_crypto.dart';
import 'open_media_frame_cipher_web.dart'
    if (dart.library.io) 'open_media_frame_cipher_native.dart';
import 'snapshot_codec.dart' show workspaceBackupByteLimit;

export 'media_frame_crypto.dart'
    show
        mediaFrameBytes,
        mediaManifestByteLimit,
        mediaFrameHeaderLength,
        newMediaArchiveHeader;

int mediaArchiveLengthLimit(WorkspaceMediaBackupLimits limits) {
  final payload =
      limits.mediaBytes + workspaceBackupByteLimit + mediaManifestByteLimit + 4;
  final frames = (payload + mediaFrameBytes - 1) ~/ mediaFrameBytes + 1;
  return payload +
      mediaFrameHeaderLength +
      frames * (mediaFramePrefixLength + mediaFrameTagBytes);
}

final class MediaFrameWriter {
  MediaFrameWriter._(
    this._write,
    this._flushOutput,
    this._closeOutput,
    this._cipher,
  );

  static Future<MediaFrameWriter> open(
    String passphrase, {
    required FutureOr<void> Function(Uint8List) write,
    FutureOr<void> Function()? flush,
    FutureOr<void> Function()? close,
  }) async {
    final header = newMediaArchiveHeader();
    try {
      await write(header);
      return MediaFrameWriter._(
        write,
        flush,
        close,
        await openMediaFrameCipher(header, passphrase, decrypt: false),
      );
    } catch (_) {
      await close?.call();
      rethrow;
    }
  }

  final FutureOr<void> Function(Uint8List) _write;
  final FutureOr<void> Function()? _flushOutput;
  final FutureOr<void> Function()? _closeOutput;
  final MediaFrameCipher _cipher;
  final _buffer = Uint8List(mediaFrameBytes);
  var _count = 0;
  var _finished = false;

  Future<void> add(List<int> input) async {
    if (_finished) throw StateError('The media archive is complete.');
    for (var index = 0; index < input.length;) {
      final length = min(mediaFrameBytes - _count, input.length - index);
      _buffer.setRange(_count, _count + length, input, index);
      _count += length;
      index += length;
      if (_count == mediaFrameBytes) await _flush();
    }
  }

  Future<void> _flush() async {
    final payload = Uint8List.sublistView(_buffer, 0, _count);
    final encrypted = await _cipher.process(payload, finalFrame: false);
    await _write(mediaFramePrefix(_count, false));
    await _write(encrypted);
    _count = 0;
  }

  Future<void> finish() async {
    if (_finished) return;
    _finished = true;
    if (_count > 0) await _flush();
    final finalTag = await _cipher.process(Uint8List(0), finalFrame: true);
    await _write(mediaFramePrefix(0, true));
    await _write(finalTag);
    await _flushOutput?.call();
  }

  Future<void> close() async {
    try {
      await _closeOutput?.call();
    } finally {
      await _cipher.close();
      _buffer.fillRange(0, _buffer.length, 0);
    }
  }
}

final class MediaFrameReader {
  MediaFrameReader._(this._input, this._cipher);

  static Future<MediaFrameReader> open(
    Stream<List<int>> source,
    String passphrase,
  ) async {
    final input = _FrameInput(source);
    try {
      final header = await input.read(mediaFrameHeaderLength);
      verifyMediaArchiveHeader(header);
      return MediaFrameReader._(
        input,
        await openMediaFrameCipher(header, passphrase, decrypt: true),
      );
    } catch (_) {
      await input.close();
      rethrow;
    }
  }

  final _FrameInput _input;
  final MediaFrameCipher _cipher;
  var _frame = Uint8List(0);
  var _position = 0;
  var _finalSeen = false;

  Stream<Uint8List> take(int length) async* {
    for (var remaining = length; remaining > 0;) {
      if (_position == _frame.length) {
        if (_finalSeen || !await _next()) {
          throw const FormatException(
            'The media backup ended before its declared size.',
          );
        }
      }
      final count = min(_frame.length - _position, remaining);
      final data = Uint8List.sublistView(_frame, _position, _position + count);
      _position += count;
      remaining -= count;
      yield data;
    }
  }

  Future<Uint8List> read(int length) async {
    final result = Uint8List(length);
    var offset = 0;
    await for (final chunk in take(length)) {
      result.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    return result;
  }

  Future<bool> _next() async {
    final prefix = await _input.read(mediaFramePrefixLength);
    final length = ByteData.sublistView(prefix).getUint32(0);
    final flag = prefix[4];
    if (length > mediaFrameBytes ||
        (flag == 0 && length == 0) ||
        flag > mediaFrameFinalFlag ||
        (flag == mediaFrameFinalFlag && length != 0)) {
      throw const FormatException('Invalid encrypted media frame.');
    }
    final block = await _input.read(length + mediaFrameTagBytes);
    _frame = await _cipher.process(
      block,
      finalFrame: flag == mediaFrameFinalFlag,
    );
    _position = 0;
    _finalSeen = flag == mediaFrameFinalFlag;
    return !_finalSeen;
  }

  Future<void> expectEnd() async {
    if (_position < _frame.length ||
        !_finalSeen && await _next() ||
        await _input.hasData()) {
      throw const FormatException('Unexpected trailing media backup data.');
    }
  }

  Future<void> close() async {
    try {
      await _input.close();
    } finally {
      await _cipher.close();
    }
  }
}

final class _FrameInput {
  _FrameInput(Stream<List<int>> source) : _source = StreamIterator(source);

  final StreamIterator<List<int>> _source;
  List<int> _chunk = const [];
  var _offset = 0;

  Future<bool> hasData() async {
    while (_offset == _chunk.length) {
      if (!await _source.moveNext()) return false;
      _chunk = _source.current;
      _offset = 0;
    }
    return true;
  }

  Future<Uint8List> read(int length) async {
    final bytes = Uint8List(length);
    var position = 0;
    while (position < bytes.length) {
      if (!await hasData()) {
        throw const FormatException('The media backup is incomplete.');
      }
      final size = min(_chunk.length - _offset, bytes.length - position);
      bytes.setRange(position, position + size, _chunk, _offset);
      position += size;
      _offset += size;
    }
    return bytes;
  }

  Future<void> close() => _source.cancel();
}
