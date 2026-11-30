@TestOn('browser')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:easy/capture/capture_archive.dart';
import 'package:easy/capture/voice_samples.dart';
import 'package:easy/storage/attachment_store.dart';
import 'package:easy/storage/media_backup.dart';
import 'package:easy/storage/src/indexed_db_workspace_store.dart';
import 'package:easy/storage/src/open_attachment_web.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:flutter_test/flutter_test.dart';

WorkspaceSnapshot _snapshot({CaptureArchiveEntry? recording, String? label}) =>
    WorkspaceSnapshot(
      workspaceJson: jsonEncode({
        'events': [],
        'tasks': [],
        'notes': [],
        if (recording != null) 'captures': [recording.toJson()],
        'testLabel': ?label,
      }),
      gymSessionJson: [],
      workoutPlanJson: [],
    );

void main() {
  test(
    'browser media backup keeps approved originals and supports a stale retry',
    () async {
      final name = 'easy.media-test.${DateTime.now().microsecondsSinceEpoch}';
      const limit = AttachmentLimits(maxAudioBytes: 8192, maxPhotoBytes: 8192);
      final originalFiles = await openBrowserAttachmentStore(
        limits: limit,
        databaseName: '$name.originals',
      );
      final restoredFiles = await openBrowserAttachmentStore(
        limits: limit,
        databaseName: '$name.restored',
      );
      addTearDown(originalFiles.close);
      addTearDown(restoredFiles.close);
      final samples = VoiceSamples()
        ..add(Uint8List(VoiceSamples.minimumBytes)..[500] = 17);
      final bytes = samples.toWav();
      final reference = await originalFiles.putBytes(
        bytes,
        kind: AttachmentKind.audio,
        declaredMimeType: 'audio/wav',
      );
      final draft = CaptureArchiveEntry(
        id: 'synthetic-voice',
        text: 'Remember the plan',
        capturedAt: DateTime.utc(2026, 11, 30),
        audio: reference,
      );
      final source = await openIndexedDbWorkspaceStore(
        databaseName: '$name.source',
        readLegacy: () async => _snapshot(recording: draft),
      );
      final target = await openIndexedDbWorkspaceStore(
        databaseName: '$name.target',
        readLegacy: () async => _snapshot(label: 'starting workspace'),
      );
      addTearDown(source.close);
      addTearDown(target.close);
      const phrase = 'synthetic test archive passphrase';
      final file = await createWorkspaceMediaBackup(
        store: source,
        attachments: originalFiles,
        passphrase: phrase,
      );
      addTearDown(file.close);
      expect(file.nativePath, isNull);
      expect(file.byteLength, greaterThan(bytes.length));

      Future<WorkspaceMediaBackupPreview> inspect(String passphrase) =>
          previewWorkspaceMediaBackup(
            store: target,
            source: file.openRead(),
            passphrase: passphrase,
          );
      await expectLater(
        inspect('Incorrect passphrase'),
        throwsA(isA<WorkspaceMediaBackupAuthenticationException>()),
      );
      final reviewed = await inspect(phrase);
      addTearDown(reviewed.close);
      expect(reviewed.attachments.single.id, reference.id);
      expect((await target.read()).revision, 1);
      await expectLater(
        restoredFiles.read(reference.id),
        throwsA(isA<AttachmentStoreException>()),
      );

      final latest = await target.save(
        WorkspaceMutation.replace(_snapshot(label: 'another tab wrote')),
        expectedRevision: 1,
      );
      Future<WorkspaceRevision> restore(WorkspaceMediaBackupPreview preview) =>
          restoreWorkspaceMediaBackup(
            store: target,
            attachments: restoredFiles,
            preview: preview,
          );
      await expectLater(
        restore(reviewed),
        throwsA(isA<WorkspaceRevisionConflict>()),
      );
      await expectLater(
        restoredFiles.read(reference.id),
        throwsA(isA<AttachmentStoreException>()),
      );

      final fresh = await inspect(phrase);
      addTearDown(fresh.close);
      final restored = await restore(fresh);
      expect(restored.revision, 3);
      expect(
        restored.snapshot.workspaceJson,
        (await source.read()).snapshot.workspaceJson,
      );
      expect(
        (await restoredFiles.read(reference.id)).bytes,
        orderedEquals(bytes),
      );
      expect((await restore(fresh)).revision, 3);
      final recovery = await target.previewBackup(
        (await target.readRecoveryBackup())!,
      );
      expect(recovery.snapshot.workspaceJson, latest.snapshot.workspaceJson);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
