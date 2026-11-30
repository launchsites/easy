import 'dart:io';

import 'media_backup_frames.dart';

Future<MediaFrameWriter> openMediaFrameFile(
  File output,
  String passphrase,
) async {
  final handle = await output.open(mode: FileMode.writeOnly);
  return MediaFrameWriter.open(
    passphrase,
    write: (bytes) async {
      await handle.writeFrom(bytes);
    },
    flush: handle.flush,
    close: handle.close,
  );
}
