import '../../storage/src/indexed_db_records.dart';
import '../sync_credentials.dart';
import 'browser_sync_storage.dart';
import 'sync_installation_paths.dart';

const _installation = 'installation';
const _activeProfile = 'active-profile';
const _activationWitness = 'profile-activated';

Future<String?> readSyncInstallation(String? databasePath) =>
    _readMarker(databasePath, _installation);

Future<String?> readActiveSyncInstallation(String? databasePath) =>
    _readMarker(databasePath, _activeProfile);

Future<bool> hasActivatedSyncInstallation(String? databasePath) async =>
    await _readMarker(databasePath, _activationWitness) != null;

Future<String?> _readMarker(String? databasePath, String key) =>
    _installationRecords(
      databasePath,
      (database) => database.transact<String?>((transaction) {
        transaction.get(key, transaction.finish);
      }),
    );

Future<void> writeSyncInstallation(String? databasePath, String value) =>
    _writeMarker(databasePath, _installation, value);

Future<void> writeActiveSyncInstallation(String? databasePath, String value) =>
    _installationRecords(
      databasePath,
      (database) => database.transact<void>((transaction) {
        transaction.put(_activeProfile, value);
        transaction.put(_activationWitness, '1');
        transaction.finish(null);
      }, write: true),
    );

Future<void> _writeMarker(String? databasePath, String key, String value) =>
    _installationRecords(
      databasePath,
      (database) => database.transact<void>((transaction) {
        transaction.put(key, value);
        transaction.finish(null);
      }, write: true),
    );

Future<SyncInstallationPaths> syncInstallationPaths(
  String? databasePath,
  String generation,
  String workspace,
) async {
  final database = '${databasePath ?? 'default'}.profile.$generation';
  return (journal: database, vault: database);
}

Future<T> lockSyncInstallation<T>(
  String? databasePath,
  Future<T> Function() install,
) async {
  try {
    return await withBrowserSyncLock(
      '${browserSyncDatabase(databasePath)}/setup',
      install,
    );
  } on BrowserSyncStorageException catch (error) {
    throw SyncVaultException(error.message);
  }
}

Future<T> _installationRecords<T>(
  String? profile,
  Future<T> Function(IndexedDbRecords) use,
) async {
  try {
    final database = await openIndexedDbRecords(browserSyncDatabase(profile));
    try {
      return await use(database);
    } finally {
      await database.close();
    }
  } catch (_) {
    throw const SyncVaultException(
      'The browser could not access its sync installation.',
    );
  }
}
