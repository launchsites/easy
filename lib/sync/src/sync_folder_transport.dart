import 'dart:typed_data';

import 'sync_security.dart';

enum SyncFolderPacket {
  bundle('easysync', SyncEnvelopeCodec.maximumBytes),
  progress('easysync-progress', 8192);

  const SyncFolderPacket(this.extension, this.maximumBytes);

  final String extension;
  final int maximumBytes;
}

typedef SyncFolderSlot = ({String name, SyncFolderPacket kind});

abstract interface class SyncFolderTransport {
  Future<Uint8List?> read(SyncFolderSlot slot);
  Future<void> publish(SyncFolderSlot slot, Uint8List bytes);
}
