import 'paired_sync_transport.dart';
import 'sync_mailbox_configuration.dart';

PairedSyncTransport openSyncMailbox(SyncMailboxConfiguration configuration) =>
    throw UnsupportedError('HTTPS mailbox exchange requires native Easy.');
