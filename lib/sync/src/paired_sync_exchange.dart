import 'dart:convert';
import 'dart:typed_data';

import '../manual_sync_workspace.dart';
import 'paired_sync_transport.dart';

/// A foreground exchange of the existing pair-encrypted journal artifacts.
/// An authenticated receipt advances a page only after journal review.
base class PairedSyncExchange {
  PairedSyncExchange({
    required this._workspace,
    required this.peerId,
    required this._transport,
  });

  final ManualSyncWorkspace _workspace;
  final String peerId;
  final PairedSyncTransport _transport;

  Future<SyncJournalExport?> send() async {
    await _requirePair();
    const slot = (kind: SyncExchangePacketKind.bundle, incoming: false);
    final pending = await _readForRetry(slot);
    await _requirePair();
    final receipt = await _readForRetry((
      kind: SyncExchangePacketKind.progress,
      incoming: true,
    ));
    SyncJournalExport? bundle;
    try {
      bundle = await _workspace.exportFor(
        peerId,
        peerProgress: receipt == null ? null : utf8.decode(receipt.bytes),
        pending: pending?.bytes,
      );
    } on FormatException {
      if (receipt == null) rethrow;
      bundle = await _workspace.exportFor(peerId, pending: pending?.bytes);
    } on SyncAuthenticationException {
      if (receipt == null) rethrow;
      bundle = await _workspace.exportFor(peerId, pending: pending?.bytes);
    }
    if (bundle != null && !bundle.retryOfPending) {
      await _requirePair();
      await _transport.publish(
        slot,
        bundle.bytes,
        priorVersion: pending?.version,
      );
    }
    return bundle;
  }

  Future<SyncExchangePacket?> _readForRetry(SyncExchangeSlot slot) async {
    try {
      return await _transport.read(slot);
    } on FormatException {
      // An interrupted folder copy may expose a partial file. The journal
      // can rebuild a bundle or retry without the damaged receipt.
      return null;
    }
  }

  Future<SyncImportPreview?> reviewIncoming() async {
    await _requirePair();
    final packet = await _transport.read((
      kind: SyncExchangePacketKind.bundle,
      incoming: true,
    ));
    if (packet == null) return null;
    return _workspace.previewIncoming(bytes: packet.bytes, senderId: peerId);
  }

  Future<void> acknowledge(
    SyncImportPreview imported,
    SyncJournalStatus committed,
  ) async {
    if (imported.senderId != peerId) {
      throw const SyncJournalException(
        'This bundle belongs to a different paired device.',
      );
    }
    _workspace.verifyCommittedImport(imported, committed);
    await _requirePair();
    const slot = (kind: SyncExchangePacketKind.progress, incoming: false);
    final previous = await _readForRetry(slot);
    final Uint8List receipt = utf8.encode(await _workspace.progressFor(peerId));
    await _requirePair();
    await _transport.publish(slot, receipt, priorVersion: previous?.version);
  }

  Future<void> _requirePair() async {
    if (!(await _workspace.status()).approvedPairKeyIds.containsKey(peerId)) {
      throw const SyncTrustException('This peer is no longer paired.');
    }
    await _workspace.verifyActiveInstallation();
  }
}
