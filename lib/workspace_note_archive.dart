part of 'main.dart';

typedef _NoteFeedbackUndo = ({
  String noteId,
  bool Function() available,
  VoidCallback perform,
});

class _VisibleNoteUndo {
  _VisibleNoteUndo(this.action);

  final _NoteFeedbackUndo action;
}

extension _WorkspaceNoteArchive on _WorkspaceState {
  void _showNoteFeedback(
    String noteId,
    String message, {
    _NoteFeedbackUndo? undo,
    VoidCallback? retry,
  }) {
    final previous = _visibleNoteUndo?.action;
    final matching =
        previous != null && previous.noteId == noteId && previous.available()
        ? previous
        : null;
    final action = undo ?? matching;
    final visible = action == null ? null : _VisibleNoteUndo(action);
    final messenger = ScaffoldMessenger.of(context)..clearSnackBars();
    _visibleNoteUndo = visible;
    final theme = Theme.of(context);
    final controller = messenger.showSnackBar(
      SnackBar(
        content: action != null && retry != null
            ? Row(
                children: [
                  Expanded(child: Text(message)),
                  TextButton(
                    onPressed: retry,
                    style: TextButton.styleFrom(
                      foregroundColor:
                          theme.snackBarTheme.actionTextColor ??
                          theme.colorScheme.inversePrimary,
                    ),
                    child: const Text('Retry'),
                  ),
                ],
              )
            : Text(message),
        showCloseIcon: action != null || retry != null,
        action: switch ((action, retry)) {
          (final undo?, _) => SnackBarAction(
            label: 'Undo',
            onPressed: undo.perform,
          ),
          (_, final retry?) => SnackBarAction(label: 'Retry', onPressed: retry),
          _ => null,
        },
      ),
    );
    if (visible != null) {
      unawaited(
        controller.closed.then((_) {
          if (identical(_visibleNoteUndo, visible)) _visibleNoteUndo = null;
        }),
      );
    }
  }

  Future<void> _requestNoteArchive(NoteItem note) async {
    if (_reviewSaving) return;
    final edits = _desktopNoteEdits;
    if (edits != null && !await edits.flush(note.id)) {
      if (mounted) {
        _showNoteFeedback(note.id, 'Save the note’s changes before moving it.');
      }
      return;
    }
    if (!mounted) return;
    final current = _activeNote(note.id);
    if (current == null || current.archivedAt != note.archivedAt) {
      _showNoteFeedback(
        note.id,
        'The note changed. Open it again before moving it.',
      );
      return;
    }
    if (current.archived) {
      if (await _restoreNoteFromArchive(current) && mounted) {
        _showNoteFeedback(current.id, 'Note unarchived.');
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
    _showNoteFeedback(
      archived.id,
      'Note archived',
      undo: (
        noteId: archived.id,
        available: () =>
            _activeNote(archived.id)?.archivedAt == archived.archivedAt,
        perform: () async {
          if (await _restoreNoteFromArchive(archived) && mounted) {
            _showNoteFeedback(archived.id, 'Note unarchived.');
          }
        },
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
        if (mounted) _showNoteFeedback(expected.id, message);
        return null;
      }
      final previous = _data;
      final current = _activeNote(expected.id);
      if (current == null ||
          current.archivedAt != expected.archivedAt ||
          at != null &&
              NoteDraft.fingerprint(NoteDraftKind.complete, current) !=
                  NoteDraft.fingerprint(NoteDraftKind.complete, expected)) {
        _showNoteFeedback(
          expected.id,
          'The note changed. Review its current version.',
        );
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
        _showNoteFeedback(
          expected.id,
          'The workspace changed. Try the archive action again.',
        );
      }
      return null;
    } on Object {
      if (mounted) _showNoteFeedback(expected.id, message);
      return null;
    }
  }
}
