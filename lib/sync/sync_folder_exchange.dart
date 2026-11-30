import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'manual_sync_workspace.dart';
import 'src/sync_folder_transport.dart';
import 'src/sync_folder_web.dart'
    if (dart.library.io) 'src/sync_folder_native.dart'
    as platform;

/// A foreground, explicitly selected handoff between already paired devices.
/// The selected folder only carries the same authenticated artifacts as a
/// manual file transfer. Each direction keeps one pending bundle.
final class SyncFolderExchange {
  SyncFolderExchange({
    required this._workspace,
    required this.peerId,
    required String path,
  }) : _folder = platform.openSyncFolder(path);

  final ManualSyncWorkspace _workspace;
  final String peerId;
  final SyncFolderTransport _folder;

  SyncFolderSlot _slot(SyncFolderPacket kind, {required bool incoming}) {
    final local = _workspace.device.fingerprint;
    final name = sha256.convert(
      utf8.encode(
        jsonEncode([
          'Easy folder exchange v1',
          _workspace.workspaceId.value,
          if (incoming) ...[peerId, local] else ...[local, peerId],
        ]),
      ),
    );
    return (name: name.toString(), kind: kind);
  }

  Future<SyncJournalExport?> send() async {
    final outgoing = _slot(SyncFolderPacket.bundle, incoming: false);
    final pending = await _readForRetry(outgoing);
    final receipt = await _readForRetry(
      _slot(SyncFolderPacket.progress, incoming: true),
    );
    SyncJournalExport? bundle;
    try {
      bundle = await _workspace.exportFor(
        peerId,
        peerProgress: receipt == null ? null : utf8.decode(receipt),
        pending: pending,
      );
    } on FormatException {
      if (receipt == null) rethrow;
      bundle = await _workspace.exportFor(peerId, pending: pending);
    } on SyncAuthenticationException {
      if (receipt == null) rethrow;
      bundle = await _workspace.exportFor(peerId, pending: pending);
    }
    if (bundle != null && !bundle.retryOfPending) {
      await _folder.publish(outgoing, bundle.bytes);
    }
    return bundle;
  }

  Future<Uint8List?> _readForRetry(SyncFolderSlot slot) async {
    try {
      return await _folder.read(slot);
    } on FormatException {
      // An interrupted copy may expose a partial file. The authenticated
      // journal can rebuild its bundle or retry without that receipt.
      return null;
    }
  }

  Future<SyncImportPreview?> reviewIncoming() async {
    final bytes = await _folder.read(
      _slot(SyncFolderPacket.bundle, incoming: true),
    );
    if (bytes == null) return null;
    return _workspace.previewIncoming(bytes: bytes, senderId: peerId);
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
    final receipt = await _workspace.progressFor(peerId);
    await _folder.publish(
      _slot(SyncFolderPacket.progress, incoming: false),
      utf8.encode(receipt),
    );
  }
}
