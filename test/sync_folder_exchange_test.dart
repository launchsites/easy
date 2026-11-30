import 'dart:io';
import 'dart:typed_data';

import 'package:easy/sync/manual_sync_workspace.dart';
import 'package:easy/sync/src/sync_folder_native.dart';
import 'package:easy/sync/src/sync_folder_transport.dart';
import 'package:easy/sync/sync_folder_exchange.dart';
import 'package:flutter_test/flutter_test.dart';

const _note = (kind: SyncRecordKind.note, id: 'shared-note');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory folder;
  late SyncDeviceCredentials leftCredentials;
  late SyncDeviceCredentials rightCredentials;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('easy-exchange-');
    folder = await Directory.fromUri(root.uri.resolve('shared')).create();
    leftCredentials = SyncDeviceCredentials(_MemoryVault());
    rightCredentials = SyncDeviceCredentials(_MemoryVault());
    addTearDown(() => root.delete(recursive: true));
  });

  Future<(ManualSyncWorkspace, ManualSyncWorkspace)> pair() async {
    final left = await ManualSyncWorkspace.create(
      credentials: leftCredentials,
      databasePath: root.uri.resolve('left.db').toFilePath(),
    );
    addTearDown(left.close);
    final right = await ManualSyncWorkspace.create(
      workspaceId: left.workspaceId,
      credentials: rightCredentials,
      databasePath: root.uri.resolve('right.db').toFilePath(),
    );
    addTearDown(right.close);
    final invitation = await left.createInvitation();
    final reply = await right.respond(invitation.code);
    final leftReview = await invitation.receiveResponse(reply.code);
    final leftApproval = await leftReview.confirmComparison(
      reply.review.comparisonCode,
    );
    final rightApproval = await reply.review.confirmComparison(
      leftReview.comparisonCode,
    );
    final leftPair = await leftReview.finish(rightApproval);
    final rightPair = await reply.review.finish(leftApproval);
    addTearDown(leftPair.discard);
    addTearDown(rightPair.discard);
    await left.approvePair(leftPair, expectedRevision: 0);
    await right.approvePair(rightPair, expectedRevision: 0);
    return (left, right);
  }

  test(
    'retries the same bytes until the paired journal completes review',
    () async {
      final (left, right) = await pair();
      final send = SyncFolderExchange(
        workspace: left,
        peerId: right.device.fingerprint,
        path: folder.path,
      );
      final receive = SyncFolderExchange(
        workspace: right,
        peerId: left.device.fingerprint,
        path: folder.path,
      );
      expect(await receive.reviewIncoming(), isNull);
      await left.writeLocalChange(
        record: _note,
        kind: SyncChangeKind.patch,
        fields: {'body': 'Only in the encrypted first page'},
      );
      final original = (await send.send())!;
      expect(original.retryOfPending, isFalse);
      final stored = (await folder.list().toList()).single as File;
      expect(await stored.readAsBytes(), original.bytes);
      expect(
        String.fromCharCodes(original.bytes),
        isNot(contains('Only in the encrypted first page')),
      );

      await left.writeLocalChange(
        record: _note,
        kind: SyncChangeKind.patch,
        fields: {'body': 'Queued while the peer was away'},
      );
      final retry = (await send.send())!;
      expect(retry.retryOfPending, isTrue);
      expect(retry.hasMore, isTrue);
      expect(retry.bytes, original.bytes);

      final pending = (await receive.reviewIncoming())!;
      await expectLater(
        receive.acknowledge(pending, await right.status()),
        throwsA(isA<SyncJournalException>()),
      );
      expect(await right.readRecord(_note), isNull);
      final saved = await right.commitIncoming(pending);
      expect(await stored.readAsBytes(), original.bytes);
      expect(
        (await right.readRecord(_note))?.fields['body']?.single.value,
        'Only in the encrypted first page',
      );

      final offline = await folder.rename(
        root.uri.resolve('offline').toFilePath(),
      );
      await expectLater(
        receive.acknowledge(pending, saved),
        throwsA(isA<SyncJournalException>()),
      );
      folder = await offline.rename(root.uri.resolve('shared').toFilePath());
      final duplicate = (await receive.reviewIncoming())!;
      expect(duplicate.changeCount, 0);
      expect(duplicate.duplicateCount, original.changeCount);
      expect((await right.commitIncoming(duplicate)).revision, saved.revision);
      await receive.acknowledge(pending, saved);

      final progress = (await folder.list().firstWhere(
        (entry) => entry.path.endsWith('.easysync-progress'),
      )) as File;
      await progress.writeAsString('Damaged progress token');
      final conservative = (await send.send())!;
      expect(conservative.retryOfPending, isTrue);
      expect(conservative.bytes, original.bytes);
      await receive.acknowledge(pending, saved);

      final next = (await send.send())!;
      expect(next.retryOfPending, isFalse);
      expect(next.bytes, isNot(original.bytes));
      final second = (await receive.reviewIncoming())!;
      final applied = await right.commitIncoming(second);
      await receive.acknowledge(second, applied);
      expect(await send.send(), isNull);
      expect(
        (await right.readRecord(_note))?.fields['body']?.single.value,
        'Queued while the peer was away',
      );
      expect(await folder.list().length, 2);
    },
  );

  test(
    'a damaged bundle is rejected and can be rebuilt from the journal',
    () async {
      final (left, right) = await pair();
      final send = SyncFolderExchange(
        workspace: left,
        peerId: right.device.fingerprint,
        path: folder.path,
      );
      final receive = SyncFolderExchange(
        workspace: right,
        peerId: left.device.fingerprint,
        path: folder.path,
      );
      await left.writeLocalChange(
        record: _note,
        kind: SyncChangeKind.patch,
        fields: {'title': 'An intact local note'},
      );
      final original = (await send.send())!;
      final shared = await folder.list().single as File;
      final corrupt = Uint8List.fromList(original.bytes);
      corrupt[corrupt.length - 1] ^= 1;
      await shared.writeAsBytes(corrupt);
      await expectLater(
        receive.reviewIncoming(),
        throwsA(isA<SyncAuthenticationException>()),
      );
      expect(await right.readRecord(_note), isNull);
      final rebuilt = (await send.send())!;
      expect(rebuilt.retryOfPending, isFalse);
      expect(rebuilt.bytes, isNot(original.bytes));
      final ready = (await receive.reviewIncoming())!;
      expect(ready.changeCount, 1);
      await right.commitIncoming(ready);
      expect(
        (await right.readRecord(_note))?.fields['title']?.single.value,
        'An intact local note',
      );
    },
  );

  test(
    'file slots reject oversized data and ignore interrupted staging',
    () async {
      final transport = openSyncFolder(folder.path);
      final slot = (
        name: List.filled(64, 'f').join(),
        kind: SyncFolderPacket.progress,
      );
      await transport.publish(slot, Uint8List.fromList([1, 2, 3]));
      final stage = await Directory.fromUri(
        folder.uri.resolve('.easy-sync-part-interrupted'),
      ).create();
      await File.fromUri(stage.uri.resolve('packet')).writeAsBytes([8]);
      expect(await transport.read(slot), [1, 2, 3]);
      await expectLater(
        transport.publish(slot, Uint8List(slot.kind.maximumBytes + 1)),
        throwsFormatException,
      );
      expect(await transport.read(slot), [1, 2, 3]);

      final live = File.fromUri(
        folder.uri.resolve('easy-sync-${slot.name}.${slot.kind.extension}'),
      );
      await live.writeAsBytes(Uint8List(slot.kind.maximumBytes + 1));
      await expectLater(transport.read(slot), throwsFormatException);
      await transport.publish(slot, Uint8List.fromList([4, 5, 6]));
      expect(await transport.read(slot), [4, 5, 6]);
      expect(await stage.exists(), isTrue);
      expect(await folder.list().length, 2);
    },
  );

  test('file slots do not follow links', () async {
    if (Platform.isWindows) return;
    final transport = openSyncFolder(folder.path);
    final slot = (
      name: List.filled(64, 'a').join(),
      kind: SyncFolderPacket.bundle,
    );
    final target = await File.fromUri(root.uri.resolve('outside'))
        .writeAsBytes([9]);
    await Link.fromUri(
      folder.uri.resolve('easy-sync-${slot.name}.${slot.kind.extension}'),
    ).create(target.path);
    await expectLater(
      transport.read(slot),
      throwsA(isA<SyncJournalException>()),
    );
    await expectLater(
      transport.publish(slot, Uint8List.fromList([1])),
      throwsA(isA<SyncJournalException>()),
    );
    expect(await target.readAsBytes(), [9]);
  });
}

final class _MemoryVault implements SyncSecretVault {
  final _secrets = <String, String>{};

  @override
  Future<String?> read(String reference) async => _secrets[reference];

  @override
  Future<void> write(String reference, String secret) async {
    _secrets[reference] = secret;
  }

  @override
  Future<void> delete(String reference) async {
    _secrets.remove(reference);
  }
}
