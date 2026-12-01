import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../sync_credentials.dart';
import 'sync_installation_paths.dart';

const _maximumMarkerBytes = 100;
const _activationWitness = 'profile-activated.json';
final _installationQueues = <String, Future<void>>{};

Future<Directory> _syncDirectory(String? databasePath) async =>
    databasePath == null
    ? Directory.fromUri(
        (await getApplicationSupportDirectory()).uri.resolve('easy/sync/'),
      )
    : File(databasePath).absolute.parent;

Future<File> _marker(String? databasePath, String name) async =>
    File.fromUri((await _syncDirectory(databasePath)).uri.resolve(name));

Future<SyncInstallationPaths> syncInstallationPaths(
  String? databasePath,
  String generation,
  String workspace,
) async {
  final root = await _syncDirectory(databasePath);
  final profiles = Directory.fromUri(root.uri.resolve('profiles/'));
  final profile = Directory.fromUri(profiles.uri.resolve('$generation/'));
  for (final directory in [profiles, profile]) {
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type != FileSystemEntityType.directory &&
        type != FileSystemEntityType.notFound) {
      throw const SyncVaultException('The sync profile folder is invalid.');
    }
  }
  return (
    journal: profile.uri.resolve('$workspace.sqlite3').toFilePath(),
    vault: profile.uri.resolve('credentials.easyvault').toFilePath(),
  );
}

Future<bool> _fileExists(File file, String invalid) async =>
    switch (await FileSystemEntity.type(file.path, followLinks: false)) {
      FileSystemEntityType.file => true,
      FileSystemEntityType.notFound => false,
      _ => throw SyncVaultException(invalid),
    };

/// Reads the authoritative marker each time. Linux preferences can cache
/// their contents for the life of a process.
Future<String?> readSyncInstallation(String? databasePath) =>
    _readMarker(databasePath, 'installation.json');

Future<String?> readActiveSyncInstallation(String? databasePath) =>
    _readMarker(databasePath, 'active-profile.json');

Future<bool> hasActivatedSyncInstallation(String? databasePath) async =>
    await _readMarker(databasePath, _activationWitness) != null;

Future<String?> _readMarker(String? databasePath, String name) async {
  try {
    final marker = await _marker(databasePath, name);
    if (!await _fileExists(marker, 'Saved sync configuration is invalid.')) {
      return null;
    }
    final file = await marker.open();
    try {
      final bytes = await file.read(_maximumMarkerBytes + 1);
      if (bytes.length > _maximumMarkerBytes) {
        throw const FormatException('Oversize sync configuration.');
      }
      return utf8.decode(bytes);
    } finally {
      await file.close();
    }
  } on FormatException {
    throw const SyncVaultException('Saved sync configuration is invalid.');
  } on FileSystemException {
    throw const SyncVaultException(
      'Saved sync configuration could not be opened.',
    );
  }
}

/// Called with the installation lock held. The flushed marker is published
/// atomically, so readers always see a complete committed value.
Future<void> writeSyncInstallation(String? databasePath, String value) =>
    _writeMarker(databasePath, 'installation.json', value);

Future<void> writeActiveSyncInstallation(
  String? databasePath,
  String value,
) async {
  await _writeMarker(databasePath, 'active-profile.json', value);
  if (!await hasActivatedSyncInstallation(databasePath)) {
    await _writeMarker(databasePath, _activationWitness, '1');
  }
}

Future<void> _writeMarker(
  String? databasePath,
  String name,
  String value,
) async {
  if (value.length > _maximumMarkerBytes) {
    throw const SyncVaultException('Saved sync configuration is invalid.');
  }
  try {
    final marker = await _marker(databasePath, name);
    await _fileExists(marker, 'Saved sync configuration is invalid.');
    final stage = await marker.parent.createTemp('.installation-');
    try {
      final prepared = File.fromUri(stage.uri.resolve('ready'));
      await prepared.writeAsString(value, flush: true);
      await prepared.rename(marker.path);
    } finally {
      await stage.delete(recursive: true);
    }
  } on FileSystemException {
    throw const SyncVaultException('Sync setup could not be saved.');
  }
}

/// Keeps setup atomic across native processes sharing a device profile.
/// The caller obtains the passphrase before entering this scope.
Future<T> lockSyncInstallation<T>(
  String? databasePath,
  Future<T> Function() install,
) async {
  final directory = await _syncDirectory(databasePath);
  final key = directory.absolute.path;
  final next = (_installationQueues[key] ?? Future<void>.value()).then(
    (_) => _lockSyncDirectory(directory, install),
  );
  late final Future<void> tail;
  void clear() {
    if (identical(_installationQueues[key], tail)) {
      _installationQueues.remove(key);
    }
  }

  tail = next.then<void>((_) => clear(), onError: (Object _) => clear());
  _installationQueues[key] = tail;
  return next;
}

Future<T> _lockSyncDirectory<T>(
  Directory directory,
  Future<T> Function() install,
) async {
  final RandomAccessFile file;
  try {
    await directory.create(recursive: true);
    final lock = File.fromUri(directory.uri.resolve('installation.lock'));
    await _fileExists(lock, 'The sync setup lock is invalid.');
    file = await lock.open(mode: FileMode.append);
  } on FileSystemException {
    throw const SyncVaultException('The sync setup lock could not be opened.');
  }
  try {
    try {
      await file.lock(FileLock.blockingExclusive);
    } on FileSystemException {
      throw const SyncVaultException('The sync setup could not be locked.');
    }
    return await install();
  } finally {
    await file.close();
  }
}
