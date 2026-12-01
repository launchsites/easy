import 'dart:convert';
import 'dart:io';

import 'package:easy/sync/manual_sync_contracts.dart';
import 'package:easy/sync/manual_sync_installation.dart';
import 'package:easy/sync/manual_sync_workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  const preferenceKey = 'easy.manualSync.installation.v1';
  late SharedPreferencesAsync prefs;
  late Directory temp;
  late _Vault vault;

  setUp(() async {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    temp = await Directory.systemTemp.createTemp(
      'easy-manual-sync-installation',
    );
    addTearDown(() => temp.delete(recursive: true));
    prefs = SharedPreferencesAsync();
    vault = _Vault();
  });

  ManualSyncInstallation installation() => ManualSyncInstallation(
    preferences: prefs,
    credentials: SyncDeviceCredentials(vault),
    databasePath: '${temp.path}/journal.sqlite3',
  );

  File marker() => File('${temp.path}/installation.json');
  File activePointer() => File('${temp.path}/active-profile.json');

  test(
    'opening Settings has no effects until explicit enable, then reuses keys',
    () async {
      final first = installation();
      expect(await first.openConfigured(), isNull);
      expect(vault.reads, 0);
      expect(await prefs.getString(preferenceKey), isNull);
      expect(await temp.list().isEmpty, isTrue);

      final id = SyncWorkspaceId.generate();
      final created = await first.enable(id);
      expect(created.workspaceId, id);
      final device = created.device.fingerprint;
      expect(await first.openConfigured(), same(created));
      await first.close();
      expect(vault.values, hasLength(2));
      expect(await prefs.getString(preferenceKey), isNull);
      final config = await marker().readAsString();
      for (final secret in vault.values.values) {
        expect(config, isNot(contains(secret)));
      }

      final reopened = installation();
      final session = (await reopened.openConfigured())!;
      expect(session.device.fingerprint, device);
      expect(session.workspaceId, id);
      await expectLater(
        reopened.enable(SyncWorkspaceId.generate()),
        throwsA(isA<SyncPairedWorkspaceException>()),
      );
      expect(vault.values, hasLength(2));
      await reopened.close();
    },
  );

  test(
    'an interrupted setup resumes only the same explicit workspace',
    () async {
      final first = installation();
      final id = SyncWorkspaceId.generate();
      vault.allowJournal = false;
      await expectLater(first.enable(id), throwsA(isA<SyncVaultException>()));
      expect(jsonDecode(await marker().readAsString()), [1, id.value, false]);
      expect(vault.values, hasLength(1));
      await first.close();

      vault.allowJournal = true;
      final resumed = installation();
      expect(await resumed.openConfigured(), isNull);
      await expectLater(
        resumed.enable(SyncWorkspaceId.generate()),
        throwsA(isA<SyncPairedWorkspaceException>()),
      );
      expect((await resumed.enable(null)).workspaceId, id);
      expect(vault.values, hasLength(2));
      await resumed.close();
    },
  );

  test(
    'an interrupted identity write does not publish a pending marker',
    () async {
      final first = installation();
      vault.allowIdentity = false;
      await expectLater(first.enable(null), throwsA(isA<SyncVaultException>()));
      expect(await marker().exists(), isFalse);
      expect(vault.values, isEmpty);
      expect(await File('${temp.path}/journal.sqlite3').exists(), isFalse);
      await first.close();
    },
  );

  test(
    'reopen migrates the legacy preference and ignores a stale cached value',
    () async {
      final id = SyncWorkspaceId.generate();
      final prior = await ManualSyncWorkspace.create(
        credentials: SyncDeviceCredentials(vault),
        workspaceId: id,
        databasePath: '${temp.path}/journal.sqlite3',
      );
      final device = prior.device.fingerprint;
      await prior.close();
      await prefs.setString(preferenceKey, jsonEncode([1, id.value, true]));
      final migrated = installation();
      expect((await migrated.openConfigured())!.device.fingerprint, device);
      await migrated.close();
      expect(jsonDecode(await marker().readAsString()), [1, id.value, true]);

      await prefs.setString(preferenceKey, '[1,"stale",false]');
      final reopened = installation();
      expect((await reopened.openConfigured())!.workspaceId, id);
      await reopened.close();
    },
  );

  test(
    'failed vault access or malformed configuration creates no identity',
    () async {
      final first = installation();
      vault.allowAccess = false;
      await expectLater(first.enable(null), throwsA(isA<SyncVaultException>()));
      expect(await marker().exists(), isFalse);
      expect(vault.values, isEmpty);
      await first.close();

      vault.allowAccess = true;
      await prefs.setString(preferenceKey, '[1,"broken",true]');
      final second = installation();
      await expectLater(
        second.openConfigured(),
        throwsA(isA<SyncVaultException>()),
      );
      await expectLater(
        second.enable(null),
        throwsA(isA<SyncVaultException>()),
      );
      expect(vault.values, isEmpty);
      expect(await temp.list().isEmpty, isTrue);
      await second.close();
    },
  );

  test('an unopenable configured journal never replaces its keys', () async {
    final first = installation();
    await first.enable(null);
    await first.close();
    final savedCredentials = Map.of(vault.values);
    await File('${temp.path}/journal.sqlite3').delete();

    final reopened = installation();
    await expectLater(
      reopened.openConfigured(),
      throwsA(isA<SyncJournalException>()),
    );
    await expectLater(
      reopened.enable(null),
      throwsA(isA<SyncJournalException>()),
    );
    expect(vault.values, savedCredentials);
    expect(await File('${temp.path}/journal.sqlite3').exists(), isFalse);
    await reopened.close();
  });

  test('a lost marker only recovers the original journal', () async {
    final id = SyncWorkspaceId.generate();
    const note = (kind: SyncRecordKind.note, id: 'earlier-note');
    final first = installation();
    final created = await first.enable(id);
    final device = created.device.fingerprint;
    final committed = await created.writeLocalChange(
      record: note,
      kind: SyncChangeKind.patch,
      fields: {'title': 'Already signed'},
    );
    await first.close();
    final savedCredentials = Map.of(vault.values);

    await marker().delete();
    final recovered = installation();
    final session = await recovered.enable(id);
    expect(session.device.fingerprint, device);
    expect((await session.status()).revision, committed.revision);
    expect(
      (await session.readRecord(note))?.fields['title']?.single.value,
      'Already signed',
    );
    expect(jsonDecode(await marker().readAsString()), [1, id.value, true]);
    await recovered.close();

    final journal = File('${temp.path}/journal.sqlite3');
    await marker().delete();
    await journal.delete();
    final damaged = installation();
    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        damaged.enable(id),
        throwsA(isA<SyncJournalException>()),
      );
      expect(await marker().exists(), isFalse);
      expect(await journal.exists(), isFalse);
      expect(vault.values, savedCredentials);
    }
    await damaged.close();

    final pendingMarker = jsonEncode([1, id.value, false]);
    await marker().writeAsString(pendingMarker);
    final pending = installation();
    await expectLater(
      pending.enable(null),
      throwsA(isA<SyncJournalException>()),
    );
    expect(await journal.exists(), isFalse);
    expect(await marker().readAsString(), pendingMarker);
    expect(vault.values, savedCredentials);
    await pending.close();
  });

  test('an existing journal key cannot authorize a replacement seed', () async {
    final id = SyncWorkspaceId.generate();
    final first = installation();
    await first.enable(id);
    await first.close();
    vault.values.remove('easy.sync.v1.device');
    final remaining = Map.of(vault.values);

    await expectLater(
      ManualSyncWorkspace.create(
        credentials: SyncDeviceCredentials(vault),
        workspaceId: id,
        databasePath: '${temp.path}/journal.sqlite3',
      ),
      throwsA(isA<SyncVaultException>()),
    );
    expect(vault.values, remaining);
  });

  test(
    'a malformed native marker stays closed even with a valid legacy value',
    () async {
      final first = installation();
      final created = await first.enable(null);
      await first.close();
      final credentials = Map.of(vault.values);
      final ready = jsonEncode([1, created.workspaceId.value, true]);
      await prefs.setString(preferenceKey, ready);
      final damaged = 'x' * 101;
      await marker().writeAsString(damaged);

      final reopened = installation();
      await expectLater(
        reopened.openConfigured(),
        throwsA(isA<SyncVaultException>()),
      );
      await expectLater(
        reopened.enable(null),
        throwsA(isA<SyncVaultException>()),
      );
      expect(vault.values, credentials);
      expect(await marker().readAsString(), damaged);
      await reopened.close();
    },
  );

  test(
    'replacing a lost journal keeps the original keys and history',
    () async {
      const note = (kind: SyncRecordKind.note, id: 'before-replacement');
      final initial = installation();
      final old = await initial.enable(null);
      final fingerprint = old.device.fingerprint;
      final previousId = old.workspaceId;
      await old.writeLocalChange(
        record: note,
        kind: SyncChangeKind.patch,
        fields: {'title': 'Former epoch'},
      );
      await initial.close();
      final priorKeys = Map.of(vault.values);
      final legacy = await marker().readAsString();
      final missing = File('${temp.path}/journal.sqlite3');
      final retained = await missing.rename('${temp.path}/retained.sqlite3');
      final previousJournal = await retained.readAsBytes();

      final recovery = installation();
      await expectLater(
        recovery.openConfigured(),
        throwsA(
          isA<SyncJournalException>().having(
            (error) => error.replacementAvailable,
            'can replace',
            true,
          ),
        ),
      );
      final reviewed = await recovery.reviewReplacement();
      await expectLater(
        recovery.replace(reviewed, joinWorkspace: previousId),
        throwsA(isA<SyncPairedWorkspaceException>()),
      );
      final replacement = await recovery.replace(reviewed);
      expect(replacement.device.fingerprint, isNot(fingerprint));
      expect(replacement.workspaceId, isNot(previousId));
      expect((await replacement.status()).revision, 0);
      expect(await replacement.readRecord(note), isNull);
      expect(await marker().readAsString(), legacy);
      expect(await retained.readAsBytes(), previousJournal);
      expect(await missing.exists(), isFalse);
      for (final entry in priorKeys.entries) {
        expect(vault.values[entry.key], entry.value);
      }
      final newId = replacement.workspaceId;
      final newFingerprint = replacement.device.fingerprint;
      await recovery.close();

      final restarted = installation();
      final reopened = (await restarted.openConfigured())!;
      expect(reopened.workspaceId, newId);
      expect(reopened.device.fingerprint, newFingerprint);
      expect((await reopened.status()).changes, 0);
      expect(await reopened.readRecord(note), isNull);
      await restarted.close();
    },
  );

  test(
    'the active pointer is published after candidate data is saved',
    () async {
      final first = installation();
      final original = await first.enable(null);
      final fingerprint = original.device.fingerprint;
      final previousId = original.workspaceId;
      final firstMarker = await marker().readAsString();
      final originalKeys = Map.of(vault.values);
      final next = installation();
      await next.openConfigured();
      final reviewed = await next.reviewReplacement();
      final path = Directory(activePointer().path);
      vault.afterWrite = (reference) async {
        if (reference.startsWith('easy.sync.v1.profile.')) await path.create();
      };
      await expectLater(
        next.replace(reviewed),
        throwsA(isA<SyncVaultException>()),
      );
      vault.afterWrite = null;
      expect(await path.exists(), isTrue);
      final profiles = Directory('${temp.path}/profiles');
      expect(
        await profiles
            .list(recursive: true)
            .any((entry) => entry.path.endsWith('.sqlite3')),
        isTrue,
      );
      expect(await marker().readAsString(), firstMarker);
      for (final entry in originalKeys.entries) {
        expect(vault.values[entry.key], entry.value);
      }
      await path.delete();
      await next.close();
      await first.close();
      final restart = installation();
      final reopened = (await restart.openConfigured())!;
      expect(reopened.workspaceId, previousId);
      expect(reopened.device.fingerprint, fingerprint);
      await restart.close();
    },
  );

  test(
    'restarting after pointer publication completes the interrupted witness',
    () async {
      final initial = installation();
      final old = await initial.enable(null);
      final previousId = old.workspaceId;
      final fingerprint = old.device.fingerprint;
      final originalMarker = await marker().readAsString();
      final replacement = installation();
      final review = await replacement.reviewReplacement();
      final witness = File('${temp.path}/profile-activated.json');
      final collision = Directory(witness.path);
      vault.afterWrite = (key) async {
        if (key.startsWith('easy.sync.v1.profile.')) await collision.create();
      };
      // Inject a failure in the post-rename witness operation. The active
      // pointer itself and the prepared vault and journal are already durable.
      await expectLater(
        replacement.replace(review),
        throwsA(isA<SyncVaultException>()),
      );
      vault.afterWrite = null;
      final pointer = await activePointer().readAsString();
      final activeId = (jsonDecode(pointer) as List<Object?>)[2] as String;
      expect(activeId, isNot(previousId.value));
      expect(await marker().readAsString(), originalMarker);
      await expectLater(old.status(), throwsA(isA<SyncVaultException>()));
      await initial.close();
      await replacement.close();

      await collision.delete();
      expect(await witness.exists(), isFalse);
      final restarted = installation();
      final reopened = (await restarted.openConfigured())!;
      expect(reopened.workspaceId.value, activeId);
      expect(reopened.device.fingerprint, isNot(fingerprint));
      expect((await reopened.status()).revision, 0);
      expect(await activePointer().readAsString(), pointer);
      expect(await witness.exists(), isTrue);
      await restarted.close();
    },
  );

  test(
    'a competing replacement invalidates old Settings and signing reviews',
    () async {
      const note = (kind: SyncRecordKind.note, id: 'stale-author');
      final first = installation();
      final second = installation();
      final retainedRoute = installation();
      final old = await first.enable(null);
      final oldId = old.workspaceId;
      final oldFingerprint = old.device.fingerprint;
      await second.openConfigured();
      final retained = (await retainedRoute.openConfigured())!;
      final peer = await ManualSyncWorkspace.create(
        credentials: SyncDeviceCredentials(_Vault()),
        workspaceId: oldId,
        databasePath: '${temp.path}/other-device.sqlite3',
      );
      addTearDown(peer.close);
      final invite = await retained.createInvitation();
      final response = await peer.respond(invite.code);
      addTearDown(response.review.cancel);
      final pairing = await invite.receiveResponse(response.code);
      addTearDown(pairing.cancel);
      final comparison = response.review.comparisonCode;
      final one = await first.reviewReplacement();
      final two = await second.reviewReplacement();
      final newEpoch = SyncWorkspaceId.generate();
      final contender = SyncWorkspaceId.generate();
      final statuses = await Future.wait([
        first
            .replace(one, joinWorkspace: newEpoch)
            .then<Object>(
              (workspace) => workspace,
              onError: (Object error) => error,
            ),
        second
            .replace(two, joinWorkspace: contender)
            .then<Object>(
              (workspace) => workspace,
              onError: (Object error) => error,
            ),
      ]);
      final winner = statuses.whereType<ManualSyncWorkspace>().single;
      expect(statuses.whereType<SyncVaultException>(), hasLength(1));
      expect([newEpoch, contender], contains(winner.workspaceId));
      expect(winner.device.fingerprint, isNot(oldFingerprint));
      expect((await winner.status()).revision, 0);
      await expectLater(retained.status(), throwsA(isA<SyncVaultException>()));
      await expectLater(
        retained.writeLocalChange(
          record: note,
          kind: SyncChangeKind.patch,
          fields: {'title': 'Stale author'},
        ),
        throwsA(isA<SyncVaultException>()),
      );
      await expectLater(
        pairing.confirmComparison(comparison),
        throwsA(isA<SyncVaultException>()),
      );
      await retainedRoute.close();
      await first.close();
      await second.close();
    },
  );

  test(
    'loss of the active pointer cannot reopen retired legacy authority',
    () async {
      final earlier = installation();
      final legacy = await earlier.enable(null);
      final legacyId = legacy.workspaceId;
      final priorMarker = await marker().readAsString();
      final later = installation();
      await later.openConfigured();
      final current = await later.replace(await later.reviewReplacement());
      final currentId = current.workspaceId;
      await later.close();
      await activePointer().delete();
      await expectLater(legacy.status(), throwsA(isA<SyncVaultException>()));
      await earlier.close();

      final restart = installation();
      await expectLater(
        restart.openConfigured(),
        throwsA(
          isA<SyncVaultException>().having(
            (error) => error.replacementAvailable,
            'can replace',
            true,
          ),
        ),
      );
      final reviewed = await restart.reviewReplacement();
      await expectLater(
        restart.replace(reviewed, joinWorkspace: legacyId),
        throwsA(isA<SyncPairedWorkspaceException>()),
      );
      final replacement = await restart.replace(reviewed);
      expect(replacement.workspaceId, isNot(anyOf(legacyId, currentId)));
      expect((await replacement.status()).changes, 0);
      expect(await marker().readAsString(), priorMarker);
      await restart.close();
    },
  );

  test(
    'passphrase setup and later unlock are distinct and cancellable',
    () async {
      final vaultPath = '${temp.path}/vault.easysync';
      final phases = <bool>[];
      bool cancel = true;
      Future<SyncPasswordVault?> open(bool forSetup, {String? filePath}) async {
        phases.add(forSetup);
        if (cancel) return null;
        return openSyncPasswordVault(
          passphrase: 'synthetic installation vault passphrase',
          filePath: filePath ?? vaultPath,
          createIfMissing: forSetup,
        );
      }

      ManualSyncInstallation newRoute() =>
          ManualSyncInstallation.withPassphrase(
            preferences: prefs,
            unlock: open,
            databasePath: '${temp.path}/journal.sqlite3',
          );

      final first = newRoute();
      expect(await first.openConfigured(), isNull);
      expect(phases, isEmpty);
      await expectLater(
        first.enable(null),
        throwsA(isA<ManualSyncTransferCancelled>()),
      );
      expect(await marker().exists(), isFalse);
      expect(await temp.list().isEmpty, isTrue);
      cancel = false;
      final device = (await first.enable(null)).device.fingerprint;
      expect(await File(vaultPath).exists(), isTrue);
      await first.close();

      final reopened = newRoute();
      cancel = true;
      await expectLater(
        reopened.openConfigured(),
        throwsA(isA<ManualSyncTransferCancelled>()),
      );
      cancel = false;
      expect((await reopened.openConfigured())!.device.fingerprint, device);
      expect(phases, [true, true, false, false]);
      await reopened.close();
    },
  );
}

final class _Vault implements SyncSecretVault {
  final values = <String, String>{};
  int reads = 0;
  bool allowAccess = true;
  bool allowIdentity = true;
  bool allowJournal = true;
  Future<void> Function(String)? afterWrite;

  @override
  Future<String?> read(String reference) async {
    reads++;
    if (!allowAccess) throw StateError('Vault is locked');
    return values[reference];
  }

  @override
  Future<void> write(String reference, String secret) async {
    final journal = reference.contains('.journal.');
    if (journal ? !allowJournal : !allowIdentity) {
      throw StateError('Interrupted setup fixture');
    }
    values[reference] = secret;
    await afterWrite?.call(reference);
  }

  @override
  Future<void> delete(String reference) async {
    values.remove(reference);
  }
}
