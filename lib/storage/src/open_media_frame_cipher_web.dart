import 'dart:typed_data';

import 'media_frame_crypto.dart';

Future<MediaFrameCipher> openMediaFrameCipher(
  Uint8List header,
  String passphrase, {
  required bool decrypt,
}) => MediaFrameCryptor.open(header, passphrase, decrypt: decrypt);
