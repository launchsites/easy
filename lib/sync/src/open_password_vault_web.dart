import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../storage/src/backup_password.dart';
import '../../storage/src/indexed_db_records.dart';
import '../sync_credentials.dart';
import 'browser_sync_storage.dart';
import 'password_vault_contract.dart';
import 'sync_wire.dart';

const _record = 'credentials';
const _version = 1;
const _saltLength = 16;
const _headerLength = 1 + _saltLength;
const _nonceLength = 12;
const _tagLength = 16;
const _overhead = _headerLength + _nonceLength + _tagLength;
const _maximumBytes = 512 * 1024;
const _maximumEntries = 2000;
const _passwordIterations = 600000;
const _cipher = 'AES-GCM';
final _referencePattern = RegExp(r'^easy\.sync\.v1\.[a-z0-9.]{1,190}$');
const _invalidVault = SyncVaultException(
  'The browser sync vault could not be opened.',
);
const _missingVault = SyncVaultException(
  'The browser has lost its saved sync vault.',
  replacementAvailable: true,
);
const _damagedVault = SyncVaultException(
  'The saved browser sync vault is damaged.',
  replacementAvailable: true,
);
const _cannotUnlock = SyncVaultException(
  'This passphrase could not unlock the browser sync vault.',
);

Future<SyncPasswordVault> openPasswordVault({
  required String passphrase,
  String? filePath,
  required bool createIfMissing,
}) async {
  try {
    validateBackupPassphrase(passphrase);
  } on ArgumentError {
    throw const SyncVaultException(
      'Enter a passphrase of up to 1,024 UTF-8 bytes.',
    );
  }
  final name = browserSyncDatabase(filePath);
  IndexedDbRecords? database;
  try {
    database = await openIndexedDbRecords(name);
    final opened = database;
    return await withBrowserSyncLock('$name/vault', () async {
      final saved = await _load(opened);
      if (saved == null && !createIfMissing) throw _missingVault;
      final header = saved == null
          ? Uint8List.fromList([_version, ...syncRandomBytes(_saltLength)])
          : Uint8List.sublistView(saved, 0, _headerLength);
      final key = await _deriveVaultKey(
        passphrase,
        Uint8List.sublistView(header, 1),
      );
      final vault = _BrowserPasswordVault(
        database: opened,
        name: name,
        header: header,
        key: key,
        stored: saved != null,
      );
      if (saved != null) await vault._open(saved);
      return vault;
    });
  } catch (error) {
    await database?.close();
    if (error is SyncVaultException) rethrow;
    if (error is BrowserSyncStorageException) {
      throw SyncVaultException(error.message);
    }
    throw _invalidVault;
  }
}

Future<web.CryptoKey> _deriveVaultKey(String passphrase, Uint8List salt) async {
  final password = utf8.encode(passphrase);
  final crypto = web.window.crypto.subtle;
  final web.CryptoKey base;
  try {
    base = await crypto
        .importKey(
          'raw',
          password.toJS,
          'PBKDF2'.toJS,
          false,
          ['deriveKey'.toJS].toJS,
        )
        .toDart;
  } finally {
    password.fillRange(0, password.length, 0);
  }
  final parameters = {
    'name': 'PBKDF2',
    'hash': 'SHA-256',
    'salt': salt.toJS,
    'iterations': _passwordIterations,
  }.jsify()!;
  return await crypto
          .deriveKey(
            parameters,
            base,
            {'name': _cipher, 'length': 256}.jsify()!,
            false,
            ['encrypt'.toJS, 'decrypt'.toJS].toJS,
          )
          .toDart
      as web.CryptoKey;
}

final class _BrowserPasswordVault implements SyncPasswordVault {
  _BrowserPasswordVault({
    required this._database,
    required String name,
    required this._header,
    required this._key,
    required this._stored,
  }) : _lock = '$name/vault',
       _binding = utf8.encode('Easy Browser Sync Vault v1\u0000$name');

  final IndexedDbRecords _database;
  final String _lock;
  final Uint8List _header;
  final List<int> _binding;
  web.CryptoKey? _key;
  bool _stored;
  bool _closed = false;
  Future<void> _pending = Future.value();

  JSAny _cipherParameters(Uint8List nonce) => {
    'name': _cipher,
    'iv': nonce.toJS,
    'additionalData': Uint8List.fromList([..._binding, ..._header]).toJS,
    'tagLength': 128,
  }.jsify()!;

  @override
  Future<String?> read(String reference) => _run(() async {
    _checkReference(reference);
    return (await _read())[reference];
  });

  @override
  Future<void> write(String reference, String secret) => _run(() async {
    _checkReference(reference);
    if (!_validSecret(secret)) throw _invalidVault;
    final entries = await _read();
    if (entries[reference] == secret) return;
    entries[reference] = secret;
    await _write(entries);
  });

  @override
  Future<void> delete(String reference) => _run(() async {
    _checkReference(reference);
    final entries = await _read();
    if (entries.remove(reference) != null) await _write(entries);
  });

  Future<T> _run<T>(Future<T> Function() operation) {
    if (_closed) {
      return Future.error(
        const SyncVaultException('The sync vault is closed.'),
      );
    }
    final next = _pending.then((_) async {
      try {
        return await withBrowserSyncLock(_lock, operation);
      } on SyncVaultException {
        rethrow;
      } catch (_) {
        throw const SyncVaultException(
          'The browser could not save or read its sync vault.',
        );
      }
    });
    _pending = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<Map<String, String>> _read() async {
    final saved = await _load(_database);
    if (saved == null) {
      if (_stored) throw _missingVault;
      return {};
    }
    final entries = await _open(saved);
    _stored = true;
    return entries;
  }

  Future<Map<String, String>> _open(Uint8List saved) async {
    for (var index = 0; index < _headerLength; index++) {
      if (saved[index] != _header[index]) {
        throw const SyncVaultException(
          'The browser sync vault changed. Close sync settings and reopen.',
        );
      }
    }
    final Uint8List plaintext;
    try {
      final end = _headerLength + _nonceLength;
      final buffer =
          await web.window.crypto.subtle
                  .decrypt(
                    _cipherParameters(
                      Uint8List.sublistView(saved, _headerLength, end),
                    ),
                    _key!,
                    Uint8List.sublistView(saved, end).toJS,
                  )
                  .toDart
              as JSArrayBuffer;
      plaintext = buffer.toDart.asUint8List();
    } catch (_) {
      throw _cannotUnlock;
    }
    try {
      final decoded = syncDecodeJson(
        utf8.decode(plaintext),
        maxChars: _maximumBytes,
        maxDepth: 2,
      );
      if (decoded is! Map<String, dynamic> ||
          decoded.length > _maximumEntries ||
          decoded.entries.any(
            (entry) =>
                !syncMatches(_referencePattern, entry.key) ||
                !_validSecret(entry.value),
          )) {
        throw _invalidVault;
      }
      return decoded.cast<String, String>();
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  Future<void> _write(Map<String, String> entries) async {
    if (entries.length > _maximumEntries) throw _invalidVault;
    final plaintext = utf8.encode(jsonEncode(entries));
    final Uint8List saved;
    try {
      if (plaintext.length > _maximumBytes - _overhead) throw _invalidVault;
      final nonce = syncRandomBytes(_nonceLength);
      final buffer =
          await web.window.crypto.subtle
                  .encrypt(_cipherParameters(nonce), _key!, plaintext.toJS)
                  .toDart
              as JSArrayBuffer;
      saved = Uint8List.fromList([
        ..._header,
        ...nonce,
        ...buffer.toDart.asUint8List(),
      ]);
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
    await _database.transact<void>((transaction) {
      transaction.putBytes(_record, saved);
      transaction.finish(null);
    }, write: true);
    _stored = true;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _pending;
    _key = null;
    await _database.close();
  }
}

Future<Uint8List?> _load(IndexedDbRecords database) =>
    database.transact<Uint8List?>((transaction) {
      transaction.getBytes(_record, (saved) {
        if (saved != null &&
            (saved.length <= _overhead ||
                saved.length > _maximumBytes ||
                saved.first != _version)) {
          throw _damagedVault;
        }
        transaction.finish(saved);
      });
    });

void _checkReference(String reference) {
  if (!syncMatches(_referencePattern, reference)) throw _invalidVault;
}

bool _validSecret(Object? secret) {
  if (secret is! String || secret.length != 44) return false;
  try {
    final bytes = base64Url.decode(secret);
    return bytes.length == 32 && base64Url.encode(bytes) == secret;
  } on FormatException {
    return false;
  }
}
