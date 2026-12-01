import 'dart:typed_data';

import 'paired_sync_transport.dart';

typedef SyncFolderPacket = SyncExchangePacketKind;

typedef SyncFolderSlot = ({String name, SyncFolderPacket kind});

abstract interface class SyncFolderTransport {
  Future<Uint8List?> read(SyncFolderSlot slot);
  Future<void> publish(SyncFolderSlot slot, Uint8List bytes);
}
