import 'src/paired_sync_exchange.dart';
import 'src/sync_mailbox_configuration.dart';
import 'src/sync_mailbox_web.dart'
    if (dart.library.io) 'src/sync_mailbox_native.dart'
    as platform;

export 'src/sync_mailbox_configuration.dart';

/// An explicitly configured, foreground exchange over one private HTTPS relay.
final class SyncMailboxExchange extends PairedSyncExchange {
  SyncMailboxExchange({
    required super.workspace,
    required super.peerId,
    required SyncMailboxConfiguration configuration,
  }) : super(transport: platform.openSyncMailbox(configuration));
}
