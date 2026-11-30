import 'dart:typed_data';

import 'package:cryptography/dart.dart';

// The versioned logical and media backup formats share this parameter set.
const _kdf = DartArgon2id(
  memory: 19 * 1024,
  iterations: 2,
  parallelism: 1,
  hashLength: 32,
  maxIsolates: 1,
);

Future<Uint8List> deriveBackupKeyBytes(
  Uint8List password,
  Uint8List salt,
) async {
  final state = _kdf.newState();
  try {
    return Uint8List.fromList(
      await state.deriveKeyBytes(password: password, nonce: salt),
    );
  } finally {
    state.tryReleaseMemory();
  }
}
