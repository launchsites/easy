import 'dart:typed_data';

import 'sync_security.dart';

enum SyncExchangePacketKind {
  bundle('easysync', SyncEnvelopeCodec.maximumBytes),
  progress('easysync-progress', 8192);

  const SyncExchangePacketKind(this.extension, this.maximumBytes);

  final String extension;
  final int maximumBytes;
}

typedef SyncExchangeSlot = ({SyncExchangePacketKind kind, bool incoming});
typedef SyncExchangePacket = ({Uint8List bytes, String? version});

abstract interface class PairedSyncTransport {
  Future<SyncExchangePacket?> read(SyncExchangeSlot slot);
  Future<void> publish(
    SyncExchangeSlot slot,
    Uint8List bytes, {
    required String? priorVersion,
  });
}
