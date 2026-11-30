import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'backup_key_derivation.dart';
import 'derive_backup_key_worker_stub.dart'
    if (dart.library.js_interop) 'derive_backup_key_worker_web.dart';

const _maxPasswordBytes = 1024;

void validateBackupPassphrase(String passphrase) {
  if (passphrase.isEmpty ||
      passphrase.length > _maxPasswordBytes ||
      utf8.encode(passphrase).length > _maxPasswordBytes) {
    throw ArgumentError(
      'Use a backup passphrase of 1 to $_maxPasswordBytes UTF-8 bytes.',
    );
  }
}

Future<SecretKeyData> deriveBackupKey(String passphrase, Uint8List salt) async {
  final material = Uint8List.fromList(utf8.encode(passphrase));
  try {
    return SecretKeyData(
      await deriveBackupKeyInWorker(material, salt) ??
          await deriveBackupKeyBytes(material, salt),
      overwriteWhenDestroyed: true,
    );
  } finally {
    material.fillRange(0, material.length, 0);
  }
}
