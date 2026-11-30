import '../../storage/src/indexed_db_records.dart';
import '../sync_credentials.dart';
import 'browser_sync_storage.dart';

const _installation = 'installation';

Future<String?> readSyncInstallation(String? databasePath) =>
    _installationRecords(
      databasePath,
      (database) => database.transact<String?>((transaction) {
        transaction.get(_installation, transaction.finish);
      }),
    );

Future<void> writeSyncInstallation(String? databasePath, String value) =>
    _installationRecords(
      databasePath,
      (database) => database.transact<void>((transaction) {
        transaction.put(_installation, value);
        transaction.finish(null);
      }, write: true),
    );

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
