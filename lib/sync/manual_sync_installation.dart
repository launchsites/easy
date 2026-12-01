import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'manual_sync_contracts.dart';
import 'manual_sync_workspace.dart';
import 'src/lock_installation_web.dart'
    if (dart.library.io) 'src/lock_installation_native.dart';
import 'src/sync_installation_paths.dart';

const _configurationKey = 'easy.manualSync.installation.v1';
const _configurationChanged = SyncVaultException(
  'The sync installation changed. Close sync settings and open them again.',
);

typedef _InstallationMarker = ({
  String? active,
  String? legacy,
  bool fromPreferences,
  bool lostActive,
});
typedef _SavedSyncInstallation = ({
  SyncWorkspaceId id,
  SyncWorkspaceId? generation,
  bool initialized,
});

typedef SyncVaultUnlock = Future<SyncPasswordVault?> Function(
  bool forSetup, {
  String? filePath,
});

final class SyncReplacementReview {
  const SyncReplacementReview._(this._route, this._marker, this._workspace);

  final Object _route;
  final _InstallationMarker _marker;
  final SyncWorkspaceId? _workspace;
}

/// One open route owns a local journal. Legacy setup keeps its existing path.
/// Replacements publish a separate active pointer after the new local vault
/// and journal are durable.
final class ManualSyncInstallation {
  ManualSyncInstallation({
    required this._preferences,
    required SyncDeviceCredentials this._credentials,
    this._databasePath,
  }) : _unlock = null;

  ManualSyncInstallation.withPassphrase({
    required this._preferences,
    required SyncVaultUnlock this._unlock,
    this._databasePath,
  }) : _credentials = null;

  final SharedPreferencesAsync _preferences;
  final SyncDeviceCredentials? _credentials;
  final SyncVaultUnlock? _unlock;
  final String? _databasePath;
  final _route = Object();
  _InstallationMarker? _observed;
  SyncPasswordVault? _passwordVault;
  String? _passwordVaultPath;
  ManualSyncWorkspace? _session;
  Future<void>? _closeFuture;
  static Future<void> _configurationQueue = Future.value();

  Future<ManualSyncWorkspace?> openConfigured() => _queue(() async {
    if (_session case final workspace?) {
      await workspace.verifyActiveInstallation();
      return workspace;
    }
    final marker = _observed = await _read();
    final saved = _decode(marker);
    if (saved == null || !saved.initialized) return null;
    if (marker.active case final pointer?) {
      await _completeActivation(pointer);
    }
    final paths = await _paths(saved);
    final credentials = await _openCredentials(
      saved.generation,
      paths?.vault,
      forSetup: false,
    );
    if (!marker.fromPreferences) {
      return _openExisting(
        saved.id,
        credentials,
        marker.active,
        paths?.journal,
      );
    }
    return lockSyncInstallation(_databasePath, () async {
      final current = await _read();
      final currentSaved = _decode(current);
      if (current.active != marker.active ||
          currentSaved?.id != saved.id ||
          currentSaved?.initialized != true) {
        throw _configurationChanged;
      }
      return _openExisting(
        saved.id,
        credentials,
        marker.active,
        null,
        publishMarker: current.fromPreferences,
      );
    });
  });

  Future<ManualSyncWorkspace> enable(SyncWorkspaceId? joinWorkspace) =>
      _queue(() async {
        final before = _observed = await _read();
        final beforeUnlock = _decode(before);
        _checkJoinWorkspace(beforeUnlock?.id, joinWorkspace);
        if (before.active case final pointer?) {
          await _completeActivation(pointer);
        }
        if (_session case final workspace?) {
          await workspace.verifyActiveInstallation();
          return workspace;
        }
        final paths = await _paths(beforeUnlock);
        final credentials = await _openCredentials(
          beforeUnlock?.generation,
          paths?.vault,
          forSetup: beforeUnlock == null,
        );
        if (beforeUnlock == null && _credentials != null) {
          // Check the system vault before creating a setup lock.
          final existing = await credentials.loadIdentity();
          existing?.destroy();
        }
        return lockSyncInstallation(_databasePath, () async {
          final marker = _observed = await _read();
          if (marker.active != before.active) throw _configurationChanged;
          final saved = _decode(marker);
          _checkJoinWorkspace(saved?.id, joinWorkspace);
          final id = saved?.id ?? joinWorkspace ?? SyncWorkspaceId.generate();
          if (saved?.initialized == true) {
            return _openExisting(
              id,
              credentials,
              marker.active,
              paths?.journal,
              publishMarker: marker.fromPreferences,
            );
          }
          if (saved == null) {
            // The vault may outlive the legacy marker. Authenticate the
            // original journal before publishing a recovered configuration.
            final existing = await credentials.loadJournalKey(id);
            if (existing != null) {
              existing.destroy();
              return _openExisting(
                id,
                credentials,
                marker.active,
                null,
                publishMarker: true,
              );
            }
            final identity =
                await credentials.loadIdentity() ??
                await credentials.createIdentity();
            identity.destroy();
            await _writeLegacy(id, initialized: false);
          }
          final workspace = await ManualSyncWorkspace.create(
            credentials: credentials,
            workspaceId: id,
            databasePath: _databasePath,
            authority: _authority(marker.active),
          );
          try {
            await _writeLegacy(id, initialized: true);
            return _session = workspace;
          } catch (_) {
            await workspace.close();
            rethrow;
          }
        });
      });

  Future<SyncReplacementReview> reviewReplacement() => _queue(() async {
    final marker = await _read();
    if (_observed != null && marker != _observed) {
      throw _configurationChanged;
    }
    if (marker.active == null && marker.legacy == null && !marker.lostActive) {
      throw const SyncVaultException(
        'There is no saved sync installation to replace.',
      );
    }
    SyncWorkspaceId? previous;
    try {
      previous = _decode(marker)?.id;
    } on SyncVaultException {
      if (marker.active != null) rethrow;
      // A malformed legacy marker stays in place as recovery material.
    }
    return SyncReplacementReview._(_route, marker, previous);
  });

  Future<ManualSyncWorkspace> replace(
    SyncReplacementReview reviewed, {
    SyncWorkspaceId? joinWorkspace,
  }) async {
    if (_closeFuture != null ||
        !identical(_route, reviewed._route) ||
        await _read() != reviewed._marker) {
      throw _configurationChanged;
    }
    if (joinWorkspace != null &&
        (reviewed._workspace == null || joinWorkspace == reviewed._workspace)) {
      throw const SyncPairedWorkspaceException(
        'Use an invitation for a different sync workspace.',
      );
    }
    final id = joinWorkspace ?? SyncWorkspaceId.generate();
    final generation = SyncWorkspaceId.generate();
    final paths = await syncInstallationPaths(
      _databasePath,
      generation.value,
      id.value,
    );
    // An abandoned dialog cannot block other windows or hold the platform lock.
    final vault = await _unlock?.call(true, filePath: paths.vault);
    if (_unlock != null && vault == null) {
      throw const ManualSyncTransferCancelled();
    }
    var adopted = false;
    try {
      return await _queue(() async {
        ManualSyncWorkspace? previousSession;
        SyncPasswordVault? previousVault;
        try {
          return await lockSyncInstallation(_databasePath, () async {
            if (await _read() != reviewed._marker) {
              throw _configurationChanged;
            }
            final credentials = vault == null
                ? _credentials!.scoped(generation)
                : SyncDeviceCredentials(vault);
            final candidate = await ManualSyncWorkspace.create(
              credentials: credentials,
              workspaceId: id,
              databasePath: paths.journal,
            );
            try {
              final ready = await candidate.status();
              if (ready.revision != 0 || ready.changes != 0) {
                throw const SyncVaultException(
                  'The replacement journal is not empty.',
                );
              }
              await writeSyncInstallation(
                paths.journal,
                jsonEncode([1, id.value, true]),
              );
            } finally {
              await candidate.close();
            }
            final pointer = jsonEncode([1, generation.value, id.value]);
            await writeActiveSyncInstallation(_databasePath, pointer);
            await _authority(pointer).verify();
            _observed = (
              active: pointer,
              legacy: null,
              fromPreferences: false,
              lostActive: false,
            );
            previousSession = _session;
            previousVault = _passwordVault;
            _session = null;
            _passwordVault = vault;
            _passwordVaultPath = paths.vault;
            adopted = true;
            return _openExisting(id, credentials, pointer, paths.journal);
          });
        } finally {
          await _closeSession(previousSession, previousVault);
        }
      });
    } finally {
      if (!adopted) await vault?.close();
    }
  }

  Future<ManualSyncWorkspace> _openExisting(
    SyncWorkspaceId id,
    SyncDeviceCredentials credentials,
    String? pointer,
    String? journalPath, {
    bool publishMarker = false,
  }) async {
    final authority = _authority(pointer);
    await authority.verify();
    final workspace = await ManualSyncWorkspace.open(
      credentials: credentials,
      workspaceId: id,
      databasePath: journalPath ?? _databasePath,
      authority: authority,
    );
    try {
      await authority.verify();
      if (publishMarker) await _writeLegacy(id, initialized: true);
      return _session = workspace;
    } catch (_) {
      await workspace.close();
      rethrow;
    }
  }

  Future<SyncInstallationPaths?> _paths(_SavedSyncInstallation? saved) async {
    if (saved case (:final id, generation: final generation?, initialized: _)) {
      return syncInstallationPaths(_databasePath, generation.value, id.value);
    }
    return null;
  }

  void _checkJoinWorkspace(SyncWorkspaceId? saved, SyncWorkspaceId? invited) {
    if (saved != null && invited != null && saved != invited) {
      throw const SyncPairedWorkspaceException(
        'This device already has a different sync workspace.',
      );
    }
  }

  Future<SyncDeviceCredentials> _openCredentials(
    SyncWorkspaceId? generation,
    String? vaultPath, {
    required bool forSetup,
  }) async {
    if (_credentials case final credentials?) {
      return generation == null ? credentials : credentials.scoped(generation);
    }
    if (_passwordVaultPath != vaultPath) {
      await _passwordVault?.close();
      _passwordVault = null;
      _passwordVaultPath = vaultPath;
    }
    final vault = _passwordVault ??= await _unlock!(
      forSetup,
      filePath: vaultPath,
    );
    if (vault == null) throw const ManualSyncTransferCancelled();
    return SyncDeviceCredentials(vault);
  }

  Future<_InstallationMarker> _read() async {
    var active = await readActiveSyncInstallation(_databasePath);
    if (active == null && await hasActivatedSyncInstallation(_databasePath)) {
      active = await readActiveSyncInstallation(_databasePath);
      if (active == null) {
        return (
          active: null,
          legacy: null,
          fromPreferences: false,
          lostActive: true,
        );
      }
    }
    if (active != null) {
      return (
        active: active,
        legacy: null,
        fromPreferences: false,
        lostActive: false,
      );
    }
    final marker = await readSyncInstallation(_databasePath);
    final legacy = marker ?? await _preferences.getString(_configurationKey);
    return (
      active: null,
      legacy: legacy,
      fromPreferences: marker == null && legacy != null,
      lostActive: false,
    );
  }

  Future<void> _completeActivation(String pointer) async {
    // A native process can stop after the pointer rename and before it writes
    // the witness. Keep the published generation authoritative on restart.
    if (!await hasActivatedSyncInstallation(_databasePath)) {
      await lockSyncInstallation(_databasePath, () async {
        if (await readActiveSyncInstallation(_databasePath) != pointer) {
          throw _configurationChanged;
        }
        if (!await hasActivatedSyncInstallation(_databasePath)) {
          await writeActiveSyncInstallation(_databasePath, pointer);
        }
      });
    }
  }

  _SavedSyncInstallation? _decode(_InstallationMarker marker) {
    if (marker.lostActive) {
      throw const SyncVaultException(
        'The active sync profile could not be found.',
        replacementAvailable: true,
      );
    }
    final value = marker.active ?? marker.legacy;
    if (value == null) return null;
    if (value.length <= 100) {
      try {
        final parsed = jsonDecode(value);
        if (marker.active != null) {
          if (parsed case [1, final String generation, final String id]) {
            return (
              id: SyncWorkspaceId(id),
              generation: SyncWorkspaceId(generation),
              initialized: true,
            );
          }
        } else if (parsed case [1, final String id, final bool ready]) {
          return (
            id: SyncWorkspaceId(id),
            generation: null,
            initialized: ready,
          );
        }
      } on FormatException {
        // Unrecognized configuration stays available for recovery.
      }
    }
    throw SyncVaultException(
      'Saved sync configuration is invalid.',
      replacementAvailable: marker.active == null,
    );
  }

  Future<void> _writeLegacy(
    SyncWorkspaceId id, {
    required bool initialized,
  }) async {
    final value = jsonEncode([1, id.value, initialized]);
    await writeSyncInstallation(_databasePath, value);
    if (await readSyncInstallation(_databasePath) != value) {
      throw const SyncVaultException('Sync setup could not be saved.');
    }
    _observed = (
      active: null,
      legacy: value,
      fromPreferences: false,
      lostActive: false,
    );
  }

  ManualSyncAuthority _authority(String? pointer) =>
      _InstallationAuthority(_databasePath, pointer);

  Future<T> _queue<T>(Future<T> Function() operation) {
    if (_closeFuture != null) {
      return Future.error(
        const SyncVaultException('Sync settings are closed.'),
      );
    }
    final next = _configurationQueue.then((_) => operation());
    _configurationQueue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> close() => _closeFuture ??= _endSession();

  Future<void> _endSession() async {
    await _configurationQueue;
    final session = _session;
    final vault = _passwordVault;
    _session = null;
    _passwordVault = null;
    await _closeSession(session, vault);
  }
}

Future<void> _closeSession(
  ManualSyncWorkspace? session,
  SyncPasswordVault? vault,
) async {
  try {
    await session?.close();
  } finally {
    await vault?.close();
  }
}

final class _InstallationAuthority implements ManualSyncAuthority {
  const _InstallationAuthority(this._databasePath, this._pointer);

  final String? _databasePath;
  final String? _pointer;

  @override
  Future<void> verify() async {
    if (await readActiveSyncInstallation(_databasePath) != _pointer ||
        _pointer == null && await hasActivatedSyncInstallation(_databasePath)) {
      throw _configurationChanged;
    }
  }

  @override
  Future<T> run<T>(Future<T> Function() operation) =>
      lockSyncInstallation(_databasePath, () async {
        await verify();
        return operation();
      });
}
