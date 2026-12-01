part of 'main.dart';

extension _WorkspaceNotePhotos on _WorkspaceState {
  Future<void> _openNotePhotos(NoteItem note) async {
    try {
      if (_desktopNoteEdits case final edits?
          when !await edits.flush(note.id)) {
        throw const NotePhotoActionFailure(
          'Save the note’s changes before managing photos.',
        );
      }
      final current = await _latestPhotoNote(note.id);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => NotePhotosDialog(
          note: current,
          onAdd: platformMediaAttachmentsAvailable
              ? () => _attachNotePhoto(current.id)
              : null,
          onRemove: (image) => _removeNotePhoto(current.id, image),
          onRead: _readNotePhoto,
          onSave: _saveNoteOriginal,
        ),
      );
    } on NotePhotoActionFailure catch (error) {
      if (mounted) _inform(error.message);
    } on Object {
      if (mounted) _inform('The note’s photos could not be opened.');
    }
  }

  Future<NoteItem> _latestPhotoNote(String noteId) async {
    if (!await _refreshNoteWorkspace()) {
      throw const NotePhotoActionFailure(
        'The workspace changed. Reopen the note to try again.',
      );
    }
    final note = _activeNote(noteId);
    if (note == null) {
      throw const NotePhotoActionFailure('This note is unavailable.');
    }
    return note;
  }

  Future<NoteItem?> _attachNotePhoto(String noteId) async {
    final picked = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Photos',
          extensions: ['jpg', 'jpeg', 'png', 'heic', 'heif'],
          mimeTypes: ['image/jpeg', 'image/png', 'image/heic', 'image/heif'],
          uniformTypeIdentifiers: [
            'public.jpeg',
            'public.png',
            'public.heic',
            'public.heif',
          ],
        ),
      ],
    );
    if (picked == null || !mounted) return null;
    final current = await _latestPhotoNote(noteId);
    final length = await picked.length();
    if (length < 1 || length > AttachmentLimits.photoByteLimit) {
      throw const NotePhotoActionFailure(
        'Choose an image file up to 25 MB.',
      );
    }
    _checkNotePhotoSpace(current, length);
    final store = await _openAttachments();
    if (store == null) {
      throw const NotePhotoActionFailure(
        'Photo storage is unavailable on this device.',
      );
    }
    final AttachmentRef image;
    try {
      image = await store.putStream(
        picked.openRead(),
        kind: AttachmentKind.photo,
        declaredMimeType: picked.mimeType,
        expectedLength: length,
      );
    } on FormatException {
      throw const NotePhotoActionFailure(
        'Choose a supported JPEG, PNG, or HEIC photo.',
      );
    }
    if (!mounted) return null;
    final latest = await _latestPhotoNote(noteId);
    if (latest.images.any((reference) => reference.id == image.id)) {
      throw const NotePhotoActionFailure('That photo is already attached.');
    }
    _checkNotePhotoSpace(latest, image.byteLength);
    return _commitNotePhotos(latest, [...latest.images, image]);
  }

  void _checkNotePhotoSpace(NoteItem note, int bytes) {
    if (note.images.length >= noteImageLimit) {
      throw const NotePhotoActionFailure(
        'This note has the maximum number of photos.',
      );
    }
    final currentBytes = note.images.fold(
      0,
      (total, image) => total + image.byteLength,
    );
    if (bytes > noteImagesByteLimit - currentBytes) {
      throw const NotePhotoActionFailure(
        'This photo would bring the note above the 64 MB limit.',
      );
    }
  }

  Future<NoteItem> _removeNotePhoto(String noteId, AttachmentRef image) async {
    final current = await _latestPhotoNote(noteId);
    if (!current.images.any((reference) => reference.id == image.id)) {
      return current;
    }
    return _commitNotePhotos(
      current,
      current.images.where((reference) => reference.id != image.id),
    );
  }

  Future<NoteItem> _commitNotePhotos(
    NoteItem current,
    Iterable<AttachmentRef> images,
  ) async {
    final previous = _data;
    if (!identical(_activeNote(current.id), current)) {
      throw const NotePhotoActionFailure(
        'The note changed. Reopen the note to try again.',
      );
    }
    final next = current.withImages(images);
    try {
      await _commitReviewedData(
        previous,
        previous.copyWith(
          notes: _upsert(previous.notes, next, (note) => note.id),
        ),
      );
    } on WorkspaceRevisionConflict {
      throw const NotePhotoActionFailure(
        'The workspace changed. Reopen the note to try again.',
      );
    }
    return next;
  }

  Future<StoredAttachment> _readNotePhoto(AttachmentRef image) async {
    try {
      final store = await _openAttachments();
      final original = await store?.read(image.id);
      if (original != null &&
          original.ref.id == image.id &&
          original.ref.format == image.format &&
          original.ref.byteLength == image.byteLength) {
        return original;
      }
    } on Object {
      // A restored note can reference a file held only on another device.
    }
    throw const NotePhotoActionFailure(
      'This original is unavailable on this device.',
    );
  }

  Future<void> _saveNoteOriginal(StoredAttachment original) async {
    final ref = original.ref;
    try {
      await _exportFile(
        original.bytes,
        'Photo-${ref.id.substring(0, 12)}.${ref.format.extension}',
        ref.mimeType,
      );
    } on BackupExportCancelled {
      return;
    }
  }
}
