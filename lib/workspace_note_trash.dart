part of 'main.dart';

extension _WorkspaceNoteTrash on _WorkspaceState {
  List<NoteTrashEntry> get _noteTrash => _data.noteTrash;

  bool _canRestoreTrashedNoteAsOriginal(NoteTrashEntry entry) =>
      !_newDesktopNoteIds.contains(entry.note.id) &&
      !_data.notes.any((note) => note.id == entry.note.id);

  Future<void> _confirmMoveNoteToTrash(NoteItem note) async {
    if (_reviewSaving) return;
    final edits = _desktopNoteEdits;
    if (edits != null && !await edits.flush(note.id)) {
      if (mounted) {
        _showNoteFeedback(note.id, 'Save the note’s changes before moving it.');
      }
      return;
    }
    if (!mounted) return;
    final current = _data.notes.where((item) => item.id == note.id).firstOrNull;
    if (current == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Move note to Recently Deleted?'),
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
            child: const Text('Move to Recently Deleted'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _moveNoteToTrash(current);
  }

  Future<bool> _moveNoteToTrash(NoteItem expected) async {
    if (!mounted || _reviewSaving) return false;
    final edits = _desktopNoteEdits;
    if (edits != null && !await edits.flush(expected.id)) {
      if (mounted) {
        _showNoteFeedback(
          expected.id,
          'Save the note’s changes before moving it.',
        );
      }
      return false;
    }
    if (!mounted || _reviewSaving) return false;
    final previous = _data;
    if (!previous.notes.any((note) => identical(note, expected))) {
      _showNoteFeedback(
        expected.id,
        'This note changed. Open it again before moving it.',
      );
      return false;
    }
    final entry = NoteTrashEntry.capture(expected, at: DateTime.now());
    final updated = previous.withNoteTrash(
      active: previous.notes.where((note) => note.id != expected.id),
      deleted: [entry, ...previous.noteTrash],
    );
    if (!await _commitNoteTrash(
      previous,
      updated,
      noteId: expected.id,
      failure: 'The note could not be moved to Recently Deleted.',
      retry: () => _moveNoteToTrash(expected),
    )) {
      return false;
    }
    if (mounted) {
      _showNoteFeedback(
        expected.id,
        'Note moved to Recently Deleted',
        undo: (
          noteId: expected.id,
          available: () =>
              _canRestoreTrashedNoteAsOriginal(entry) &&
              _noteTrash.any(
                (value) =>
                    value.id == entry.id &&
                    jsonEncode(value.toJson()) == jsonEncode(entry.toJson()),
              ),
          perform: () => _restoreTrashedNote(entry),
        ),
      );
    }
    return true;
  }

  Future<bool> _restoreTrashedNote(
    NoteTrashEntry entry, {
    bool asCopy = false,
  }) async {
    if (!mounted || _reviewSaving) return false;
    final previous = _data;
    final archived = previous.noteTrash
        .where((item) => item.id == entry.id)
        .firstOrNull;
    if (archived == null) {
      _showNoteFeedback(
        entry.note.id,
        'This note is no longer in Recently Deleted.',
      );
      return false;
    }
    if (!identical(entry, archived) &&
        jsonEncode(entry.toJson()) != jsonEncode(archived.toJson())) {
      _showNoteFeedback(
        entry.note.id,
        'This deleted note changed. Review it again before restoring.',
      );
      return false;
    }
    if (!asCopy && !_canRestoreTrashedNoteAsOriginal(entry)) {
      _showNoteFeedback(
        entry.note.id,
        'This note is already in your workspace. You can restore a copy.',
      );
      return false;
    }

    final restored = asCopy
        ? archived.note.withId(freshNoteIdentity())
        : archived.note;
    final updated = previous.withNoteTrash(
      active: [...previous.notes, restored],
      deleted: previous.noteTrash.where((item) => item.id != archived.id),
    );
    if (!await _commitNoteTrash(
      previous,
      updated,
      noteId: entry.note.id,
      failure: 'The note could not be restored.',
      retry: () => _restoreTrashedNote(entry, asCopy: asCopy),
    )) {
      return false;
    }
    if (mounted) {
      _showNoteFeedback(
        entry.note.id,
        asCopy ? 'Note restored as a copy' : 'Note restored',
      );
    }
    return true;
  }

  Future<bool> _commitNoteTrash(
    WorkspaceData previous,
    WorkspaceData updated, {
    required String noteId,
    required String failure,
    required VoidCallback retry,
  }) async {
    try {
      await _commitReviewedData(previous, updated);
      return true;
    } on WorkspaceRevisionConflict {
      if (mounted) {
        _showNoteFeedback(
          noteId,
          'This workspace changed in another window. Reload to try again.',
        );
      }
      return false;
    } on Object {
      if (mounted) {
        _showNoteFeedback(noteId, failure, retry: retry);
      }
      return false;
    }
  }
}
