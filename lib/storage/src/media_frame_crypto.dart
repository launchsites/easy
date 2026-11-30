import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'backup_password.dart';
import 'media_backup_contracts.dart';
import 'snapshot_codec.dart' show workspaceBackupByteLimit;

const mediaFrameBytes = 64 * 1024;
const mediaManifestByteLimit = 4 * 1024 * 1024;
const _formatVersion = 1;
const _saltOffset = 9;
const _nonceOffset = _saltOffset + 16;
const mediaFrameHeaderLength = _nonceOffset + 4;
const mediaFrameTagBytes = 16;
const mediaFramePrefixLength = 5;
const mediaFrameFinalFlag = 1;
const _maximumPayload =
    WorkspaceMediaBackupLimits.maximumMediaBytes +
    workspaceBackupByteLimit +
    mediaManifestByteLimit +
    4;
const _maximumFrames =
    (_maximumPayload + mediaFrameBytes - 1) ~/ mediaFrameBytes + 1;

Uint8List newMediaArchiveHeader() {
  final result = Uint8List(mediaFrameHeaderLength)
    ..setRange(0, mediaArchiveMagic.length, mediaArchiveMagic)
    ..[mediaArchiveMagic.length] = _formatVersion;
  final random = Random.secure();
  for (var index = _saltOffset; index < result.length; index++) {
    result[index] = random.nextInt(256);
  }
  return result;
}

void verifyMediaArchiveHeader(Uint8List bytes) {
  if (bytes.length != mediaFrameHeaderLength ||
      bytes[mediaArchiveMagic.length] != _formatVersion) {
    throw const FormatException('Unsupported media backup format.');
  }
  for (var index = 0; index < mediaArchiveMagic.length; index++) {
    if (bytes[index] != mediaArchiveMagic[index]) {
      throw const FormatException('Unsupported media backup format.');
    }
  }
}

Uint8List mediaFramePrefix(int length, bool finalFrame) {
  final prefix = Uint8List(mediaFramePrefixLength)
    ..[4] = finalFrame ? mediaFrameFinalFlag : 0;
  ByteData.sublistView(prefix).setUint32(0, length);
  return prefix;
}

abstract interface class MediaFrameCipher {
  Future<Uint8List> process(Uint8List data, {required bool finalFrame});
  Future<void> close();
}

final class MediaFrameCryptor implements MediaFrameCipher {
  MediaFrameCryptor._(this._header, this._key, this._decrypt);

  final Uint8List _header;
  final SecretKeyData _key;
  final bool _decrypt;
  final _cipher = AesGcm.with256bits();
  var _counter = 0;
  var _closed = false;
  var _busy = false;

  static Future<MediaFrameCryptor> open(
    Uint8List header,
    String passphrase, {
    required bool decrypt,
  }) async {
    final SecretKeyData key;
    try {
      final passwordKey = await deriveBackupKey(
        passphrase,
        Uint8List.sublistView(header, _saltOffset, _nonceOffset),
      );
      try {
        key = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
          secretKey: passwordKey,
          info: utf8.encode('Easy Media Backup v1\u0000'),
        );
      } finally {
        passwordKey.destroy();
      }
    } catch (_) {
      throw const WorkspaceMediaBackupException(
        'The media encryption key could not be created.',
      );
    }
    return MediaFrameCryptor._(Uint8List.fromList(header), key, decrypt);
  }

  @override
  Future<Uint8List> process(Uint8List bytes, {required bool finalFrame}) async {
    if (_closed || _busy) {
      throw const WorkspaceMediaBackupException(
        'The media backup cipher is unavailable.',
      );
    }
    if (_counter >= _maximumFrames) {
      throw const WorkspaceMediaBackupException(
        'The media archive contains too many frames.',
      );
    }
    final length = bytes.length - (_decrypt ? mediaFrameTagBytes : 0);
    if (length < 0) {
      throw const FormatException('Invalid encrypted media frame.');
    }
    final nonce = Uint8List(12)..setRange(0, 4, _header, _nonceOffset);
    // The maximum archive length keeps the upper 32 bits of the counter zero.
    ByteData.sublistView(nonce).setUint32(8, _counter++);
    final aad = [..._header, ...nonce, ...mediaFramePrefix(length, finalFrame)];
    _busy = true;
    try {
      if (_decrypt) {
        final opened = await _cipher.decrypt(
          SecretBox(
            Uint8List.sublistView(bytes, 0, length),
            nonce: nonce,
            mac: Mac(Uint8List.sublistView(bytes, length)),
          ),
          secretKey: _key,
          aad: aad,
        );
        return opened is Uint8List ? opened : Uint8List.fromList(opened);
      }
      final sealed = await _cipher.encrypt(
        bytes,
        secretKey: _key,
        nonce: nonce,
        aad: aad,
      );
      final cipherLength = sealed.cipherText.length;
      final tag = sealed.mac.bytes;
      return Uint8List(cipherLength + tag.length)
        ..setRange(0, cipherLength, sealed.cipherText)
        ..setRange(cipherLength, cipherLength + tag.length, tag);
    } on SecretBoxAuthenticationError {
      await close();
      throw const WorkspaceMediaBackupAuthenticationException();
    } finally {
      _busy = false;
      if (finalFrame) await close();
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _key.destroy();
  }
}
