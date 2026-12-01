import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'src/paired_sync_exchange.dart';
import 'src/paired_sync_transport.dart';
import 'src/sync_folder_transport.dart';
import 'src/sync_folder_web.dart'
    if (dart.library.io) 'src/sync_folder_native.dart'
    as platform;

/// A foreground exchange using an explicitly selected shared folder.
final class SyncFolderExchange extends PairedSyncExchange {
  SyncFolderExchange({
    required super.workspace,
    required super.peerId,
    required String path,
  }) : super(
         transport: _FolderExchangeTransport(
           platform.openSyncFolder(path),
           workspace: workspace.workspaceId.value,
           local: workspace.device.fingerprint,
           peer: peerId,
         ),
       );
}

final class _FolderExchangeTransport implements PairedSyncTransport {
  _FolderExchangeTransport(
    this._folder, {
    required String workspace,
    required String local,
    required String peer,
  }) : _outgoing = _folderName(workspace, local, peer),
       _incoming = _folderName(workspace, peer, local);

  final SyncFolderTransport _folder;
  final String _outgoing;
  final String _incoming;

  SyncFolderSlot _file(SyncExchangeSlot slot) =>
      (name: slot.incoming ? _incoming : _outgoing, kind: slot.kind);

  @override
  Future<SyncExchangePacket?> read(SyncExchangeSlot slot) async {
    final bytes = await _folder.read(_file(slot));
    return bytes == null ? null : (bytes: bytes, version: null);
  }

  @override
  Future<void> publish(
    SyncExchangeSlot slot,
    Uint8List bytes, {
    required String? priorVersion,
  }) => _folder.publish(_file(slot), bytes);
}

String _folderName(String workspace, String from, String to) => sha256
    .convert(
      utf8.encode(jsonEncode(['Easy folder exchange v1', workspace, from, to])),
    )
    .toString();
