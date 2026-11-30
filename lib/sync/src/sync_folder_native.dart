import 'dart:io';
import 'dart:typed_data';

import 'sync_folder_transport.dart';
import 'sync_journal_types.dart';

SyncFolderTransport openSyncFolder(String path) => _LocalSyncFolder(path);

final class _LocalSyncFolder implements SyncFolderTransport {
  _LocalSyncFolder(String path) : _root = Directory(path).absolute;

  final Directory _root;
  static final _slotName = RegExp(r'^[0-9a-f]{64}$');

  Future<File> _file(SyncFolderSlot slot) async {
    if (!_slotName.hasMatch(slot.name) || slot.name.length != 64) {
      throw ArgumentError.value(slot.name, 'slot', 'Invalid sync folder slot.');
    }
    final folder = Directory(await _root.resolveSymbolicLinks());
    return File.fromUri(
      folder.uri.resolve('easy-sync-${slot.name}.${slot.kind.extension}'),
    );
  }

  Future<FileSystemEntityType> _check(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.notFound) {
      throw const SyncJournalException(
        'The exchange slot is occupied by a folder or link.',
      );
    }
    return type;
  }

  @override
  Future<Uint8List?> read(SyncFolderSlot slot) async {
    try {
      final file = await _file(slot);
      if (await _check(file) == FileSystemEntityType.notFound) return null;
      final reader = await file.open();
      try {
        final size = await reader.length();
        final maximum = slot.kind.maximumBytes;
        if (size < 1 || size > maximum) {
          throw const FormatException('Invalid exchange file size.');
        }
        // A shared filesystem can expose a file that changes while being read.
        final bytes = await reader.read(size + 1);
        if (bytes.length != size) {
          throw const FormatException('The exchange file changed during read.');
        }
        return bytes;
      } finally {
        await reader.close();
      }
    } on FileSystemException {
      throw const SyncJournalException('The exchange folder cannot be read.');
    }
  }

  @override
  Future<void> publish(SyncFolderSlot slot, Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > slot.kind.maximumBytes) {
      throw const FormatException('Invalid exchange file size.');
    }
    Directory? staging;
    try {
      final file = await _file(slot);
      await _check(file);
      staging = await file.parent.createTemp('.easy-sync-part-');
      final staged = File.fromUri(staging.uri.resolve('packet'));
      await staged.writeAsBytes(bytes, flush: true);
      await _check(file);
      // The staging directory is on the same filesystem as the destination.
      await staged.rename(file.path);
    } on FileSystemException {
      throw const SyncJournalException(
        'The exchange folder could not save this file. Try again.',
      );
    } finally {
      if (staging != null) {
        try {
          await staging.delete(recursive: true);
        } on FileSystemException {
          // A closed or disconnected mount can leave an ignored staging path.
        }
      }
    }
  }
}
