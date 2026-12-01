import 'dart:convert';

import 'package:easy/notes/note_images.dart';
import 'package:easy/notes/note_model.dart';
import 'package:easy/notes/note_photos_dialog.dart';
import 'package:easy/storage/attachment_store.dart';
import 'package:easy/sync/src/workspace_sync_record.dart';
import 'package:easy/sync/workspace_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _note = NoteItem(
  id: 'note',
  title: 'Reference',
  body: 'Markdown',
  updated: DateTime.utc(2026, 12, 1),
);
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
);

AttachmentRef _image(int id, {int? size, AttachmentFormat? format}) =>
    AttachmentRef(
      id: id.toRadixString(16).padLeft(64, '0'),
      format: format ?? AttachmentFormat.png,
      byteLength: size ?? _png.length,
    );

void main() {
  test('photo metadata survives editing and sync without original bytes', () {
    final supplied = [_image(1), _image(2)];
    final archived = _note.withImages(supplied).withArchive(_note.updated);
    supplied.clear();
    final edited = archived
        .withContent(title: 'Edited', body: 'Changed')
        .withId('copy');
    expect(edited.images, hasLength(2));
    expect(() => edited.images.clear(), throwsUnsupportedError);
    expect(edited.archivedAt, _note.updated);
    final saved = edited.toJson();
    expect(NoteItem.fromJson(saved).toJson(), saved);
    final projected = WorkspaceSyncRecord.fromSaved(SyncRecordKind.note, saved);
    final received = WorkspaceSyncRecord.fromJournalVersion(
      projected.key,
      projected.document,
    );
    expect(received.document, saved);
    expect(jsonEncode(received.document), isNot(contains(base64Encode(_png))));
    expect(_note.toJson(), isNot(contains('images')));
  });

  test('invalid formats, references and photo limits fail closed', () {
    expect(
      () => _note.withImages([_image(1, format: AttachmentFormat.wav)]),
      throwsFormatException,
    );
    expect(
      () => _note.withImages([_image(1), _image(1)]),
      throwsFormatException,
    );
    expect(
      () => _note.withImages(List.generate(noteImageLimit + 1, _image)),
      throwsFormatException,
    );
    final large = [
      for (var i = 0; i < 3; i++)
        _image(i, size: AttachmentLimits.photoByteLimit),
    ];
    expect(() => _note.withImages(large), throwsFormatException);
    final image = _image(1).toJson();
    for (final altered in [
      {...image, 'mimeType': 'image/svg+xml'},
      {...image, 'id': '../../photo.png'},
      {...image, 'path': '/elsewhere/photo.png'},
      {...image, 'byteLength': AttachmentLimits.photoByteLimit + 1},
    ]) {
      expect(() => readNoteImages([altered]), throwsFormatException);
    }
  });

  testWidgets('photo management reads only on request and preserves retries', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var attempts = 0;
    var reads = 0;
    var removes = 0;
    StoredAttachment? saved;
    final image = _image(1);
    final original = StoredAttachment(ref: image, bytes: _png);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => NotePhotosDialog(
                  note: _note,
                  onAdd: () async {
                    if (attempts++ == 0) {
                      throw const NotePhotoActionFailure(
                        'Photo storage is full.',
                      );
                    }
                    return _note.withImages([image]);
                  },
                  onRemove: (ref) async {
                    expect(ref, same(image));
                    removes++;
                    return _note;
                  },
                  onRead: (ref) async {
                    expect(ref, same(image));
                    reads++;
                    return original;
                  },
                  onSave: (value) async {
                    saved = value;
                  },
                ),
              ),
              child: const Text('Show photos'),
            ),
          ),
        ),
      ),
    );
    Future<void> press(String text) async {
      final button = find.text(text).hitTestable();
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    final viewPhoto = find.text('View photo 1');
    await press('Show photos');
    await press('Attach photo');
    expect(find.text('Photo storage is full.'), findsOneWidget);
    await press('Attach photo');
    expect(viewPhoto, findsOneWidget);
    expect(reads, 0);
    await press('View photo 1');
    expect(reads, 1);
    await press('Save original');
    expect(saved, same(original));
    await press('Close');
    await tester.tap(find.byTooltip('Remove photo 1').hitTestable());
    await tester.pumpAndSettle();
    await press('Cancel');
    expect(removes, 0);
    expect(viewPhoto, findsOneWidget);
    await tester.tap(find.byTooltip('Remove photo 1').hitTestable());
    await tester.pumpAndSettle();
    await press('Remove photo');
    expect(removes, 1);
    expect(viewPhoto, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
