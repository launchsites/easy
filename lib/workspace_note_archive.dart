part of 'main.dart';

extension _WorkspaceNoteArchive on _WorkspaceState {
  Future<void> _requestNoteArchive(NoteItem note) async {
    if (_reviewSaving) return;
    final edits = _desktopNoteEdits;
    if (edits != null && !await edits.flush(note.id)) {
      if (mounted) _inform('Save the note’s changes before moving it.');
      return;
    }
    if (!mounted) return;
    final current = _activeNote(note.id);
    if (current == null || current.archivedAt != note.archivedAt) {
      _inform('The note changed. Open it again before moving it.');
      return;
    }
    if (current.archived) {
      if (await _restoreNoteFromArchive(current) && mounted) {
        _inform('Note unarchived.');
      }
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Archive note?'),
        content: Text(
          _recordTitle(current),
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Archive note'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    final archived = await _saveNoteArchiveState(
      current,
      DateTime.now().toUtc(),
    );
    if (!mounted || archived == null) return;
    if (_inspected case NoteItem(:final id) when id == archived.id) {
      _closeDesktopRecord();
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Note archived'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            if (await _restoreNoteFromArchive(archived) && mounted) {
              _inform('Note unarchived.');
            }
          },
        ),
      ),
    );
  }

  Future<bool> _restoreNoteFromArchive(NoteItem note) async =>
      note.archived && await _saveNoteArchiveState(note, null) != null;

  Future<NoteItem?> _saveNoteArchiveState(
    NoteItem expected,
    DateTime? at,
  ) async {
    final message = at == null
        ? 'The note could not be unarchived.'
        : 'The note could not be archived.';
    try {
      if (!await _refreshSavedWorkspace()) {
        if (mounted) _inform(message);
        return null;
      }
      final previous = _data;
      final current = _activeNote(expected.id);
      if (current == null ||
          current.archivedAt != expected.archivedAt ||
          at != null &&
              NoteDraft.fingerprint(NoteDraftKind.complete, current) !=
                  NoteDraft.fingerprint(NoteDraftKind.complete, expected)) {
        _inform('The note changed. Review its current version.');
        return null;
      }
      final next = current.withArchive(at);
      await _commitReviewedData(
        previous,
        previous.copyWith(
          notes: _upsert(previous.notes, next, (note) => note.id),
        ),
      );
      return next;
    } on WorkspaceRevisionConflict {
      if (mounted) {
        _inform('The workspace changed. Try the archive action again.');
      }
      return null;
    } on Object {
      if (mounted) _inform(message);
      return null;
    }
  }
}
