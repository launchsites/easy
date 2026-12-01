part of 'main.dart';

extension _WorkspaceNoteRecovery on _WorkspaceState {
  Future<void> _confirmDuplicateNote(NoteItem note) async {
    if (_reviewSaving) return;
    final NoteItem? source;
    try {
      if (await _desktopNoteEdits?.flush(note.id) == false ||
          !await _refreshSavedWorkspace()) {
        if (mounted) {
          _showNoteFeedback(
            note.id,
            'Save the note’s changes before duplicating it.',
          );
        }
        return;
      }
      source = _activeNote(note.id);
    } on Object {
      if (mounted) {
        _showNoteFeedback(note.id, 'The saved note could not be opened.');
      }
      return;
    }
    if (!mounted) return;
    if (source == null) {
      _showNoteFeedback(note.id, 'This note is no longer available.');
      return;
    }
    final title = _recordTitle(source);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Duplicate note?'),
        content: Text('Save a local copy of “$title”.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Create copy'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _saveNoteDuplicate(source, source.withId(freshNoteIdentity()));
    }
  }

  Future<void> _saveNoteDuplicate(
    NoteItem source,
    NoteItem copy, {
    bool reportSuccess = false,
  }) async {
    if (!mounted || _reviewSaving) return;
    try {
      if (!await _refreshSavedWorkspace()) {
        if (mounted) {
          _showNoteFeedback(
            source.id,
            'The workspace changed. Open the note again.',
          );
        }
        return;
      }
      final savedCopy = _activeNote(copy.id);
      if (savedCopy != null) {
        if (jsonEncode(savedCopy.toJson()) != jsonEncode(copy.toJson())) {
          _showNoteFeedback(
            source.id,
            'This copy changed. Open it from Notes.',
          );
          return;
        }
      } else {
        final previous = _data;
        final current = _activeNote(source.id);
        if (current == null ||
            jsonEncode(current.toJson()) != jsonEncode(source.toJson())) {
          _showNoteFeedback(
            source.id,
            'This note changed. Review it before creating a copy.',
          );
          return;
        }
        await _commitReviewedData(
          previous,
          previous.copyWith(notes: [...previous.notes, copy]),
          operationId: 'duplicate-${copy.id}',
        );
      }
    } on Object {
      if (mounted) {
        _showNoteFeedback(
          source.id,
          'The note copy could not be confirmed.',
          retry: () => _saveNoteDuplicate(source, copy, reportSuccess: true),
        );
      }
      return;
    }
    if (mounted) {
      if (reportSuccess) _showNoteFeedback(source.id, 'Note copied');
      await _openLinkedSourceNote(copy);
    }
  }

  Future<void> _openNoteRecovery() async {
    final media = MediaQuery.of(context);
    final opened = await showDialog<NoteItem>(
      context: context,
      animationStyle: media.disableAnimations || media.reduceMotion
          ? AnimationStyle.noAnimation
          : null,
      builder: (_) => NoteRecoveryDialog(
        read: _noteRecoverySnapshot,
        recoverDraft: _recoverNoteDraft,
        discardDraft: _discardNoteDraft,
        restoreArchived: _restoreNoteFromArchive,
        restoreDeleted: (entry, {required asCopy}) =>
            _restoreTrashedNote(entry, asCopy: asCopy),
      ),
    );
    if (opened != null && mounted) await _openLinkedSourceNote(opened);
  }

  Iterable<NoteDraft> get _inMemoryNoteDrafts sync* {
    yield* _desktopNoteEdits?.pendingRecovery ?? const [];
    if (_activeNoteDraft?.current case final draft?) yield draft;
  }

  Future<T> _withQuickCaptureNoteDraft<T>(
    Future<T> Function(Future<bool> Function(NoteItem?) checkpoint) open,
  ) async {
    NoteDraftWriter? writer;
    try {
      return await open((note) {
        if (note == null) return writer?.discard() ?? Future.value(true);
        final active = writer ??= NoteDraftWriter(
          _noteDraftStore,
          NoteDraftKind.complete,
        );
        _activeNoteDraft ??= active;
        return active.checkpoint(note, base: null);
      });
    } finally {
      if (writer case final active?) {
        try {
          if (!await active.ensurePersisted() && mounted) {
            _inform('The latest draft could not be written to this device.');
          }
        } finally {
          if (identical(_activeNoteDraft, active)) _activeNoteDraft = null;
        }
      }
    }
  }

  Future<void> _editWorkspaceNote(
    NoteItem note, {
    bool propertiesOnly = false,
  }) async {
    if (_activeNoteDraft != null || _reviewSaving) return;
    final writer = NoteDraftWriter(_noteDraftStore, NoteDraftKind.complete);
    final base = NoteDraft.fingerprint(NoteDraftKind.complete, note);
    _activeNoteDraft = writer;
    final persistence = NoteEditPersistence(
      checkpoint: (value) => writer.checkpoint(value, base: base),
      save: (value, {required asCopy}) async {
        final fingerprint = NoteDraft.fingerprint(
          NoteDraftKind.complete,
          value,
        );
        if (fingerprint == base && !asCopy) {
          await writer.acknowledge(writer.current);
          return NoteEditSaveResult.saved;
        }
        final checkpoint = writer.current;
        if (checkpoint == null ||
            NoteDraft.fingerprint(NoteDraftKind.complete, checkpoint.note) !=
                fingerprint) {
          unawaited(writer.checkpoint(value, base: base));
        }
        return switch (await _recoverNoteDraft(
          writer.current!,
          asCopy: asCopy,
        )) {
          NoteRecoveryResult.recovered => NoteEditSaveResult.saved,
          NoteRecoveryResult.conflict => NoteEditSaveResult.conflict,
          NoteRecoveryResult.failed ||
          NoteRecoveryResult.changed => NoteEditSaveResult.failed,
        };
      },
    );
    try {
      await _showEditor(
        RecordEditor(
          date: _today,
          kind: RecordKind.note,
          note: note,
          noteTargets: _noteTargets(),
          notePropertiesOnly: propertiesOnly,
          notePersistence: persistence,
        ),
      );
    } finally {
      try {
        if (!await writer.ensurePersisted() && mounted) {
          _inform('The latest draft could not be written to this device.');
        }
      } finally {
        _activeNoteDraft = null;
      }
    }
  }

  Future<NoteRecoverySnapshot> _noteRecoverySnapshot() async {
    try {
      await _refreshSavedWorkspace();
    } catch (_) {
      // The local journal can still be reviewed while the workspace is unavailable.
    }
    final drafts = <String, NoteDraft>{};
    var damaged = 0;
    var readFailed = false;
    try {
      final stored = await _noteDraftStore.read();
      drafts.addAll({for (final draft in stored.drafts) draft.id: draft});
      damaged = stored.damaged;
    } catch (_) {
      readFailed = true;
    }
    for (final draft in _inMemoryNoteDrafts) {
      drafts[draft.id] = draft;
    }
    final notes = {for (final note in _data.notes) note.id: note};
    final deleted = _noteTrash;
    final archived = notes.values.where((note) => note.archived).toList()
      ..sort((a, b) => b.archivedAt!.compareTo(a.archivedAt!));
    final visible = <NoteDraft>[];
    final restorable = <String>{};
    for (final draft in drafts.values) {
      final original = notes[draft.note.id];
      final copy = notes[draft.copyId];
      if (original != null && draft.matchesSaved(original) ||
          copy != null && draft.matchesSaved(copy)) {
        continue;
      }
      visible.add(draft);
      if (draft.canApplyTo(original)) restorable.add(draft.id);
    }
    visible.sort((a, b) => b.editedAt.compareTo(a.editedAt));
    return NoteRecoverySnapshot(
      drafts: visible,
      deleted: deleted,
      archived: archived,
      restorableDraftIds: restorable,
      restorableDeletedIds: {
        for (final entry in deleted)
          if (_canRestoreTrashedNoteAsOriginal(entry)) entry.id,
      },
      damagedDrafts: damaged,
      draftReadFailed: readFailed,
    );
  }

  /// Use the latest durable revision before applying a draft. Pending changes
  /// elsewhere in this window must finish before replacing its view of the store.
  Future<bool> _refreshSavedWorkspace() async {
    await _pendingSave;
    if (!mounted || _reviewSaving) return false;
    final revision = await _store!.read();
    if (!mounted || _reviewSaving) return false;
    if (revision.revision == _persistedRevision) return true;
    if (!identical(_data, _savedWorkspace) ||
        !identical(_gymSessions, _savedGymSessions) ||
        !identical(_workoutPlans, _savedWorkoutPlans)) {
      return false;
    }
    await _loadRevision(revision);
    return mounted;
  }

  NoteItem? _activeNote(String id) =>
      _data.notes.where((note) => note.id == id).firstOrNull;

  Future<NoteDraft?> _latestNoteDraft(String id) async {
    final inMemory = _inMemoryNoteDrafts
        .where((draft) => draft.id == id)
        .firstOrNull;
    if (inMemory != null) return inMemory;
    final stored = await _noteDraftStore.read();
    return stored.drafts.where((draft) => draft.id == id).firstOrNull;
  }

  Future<void> _acknowledgeNoteDraft(NoteDraft draft) async {
    final active = _activeNoteDraft;
    if (active?.current?.id == draft.id) {
      await active!.acknowledge(draft);
      return;
    }
    try {
      await _noteDraftStore.remove(draft);
    } catch (_) {
      // A canonical save is still valid. Matching checkpoints are hidden.
    }
    _desktopNoteEdits?.resolveRecovery(draft);
  }

  Future<NoteRecoveryResult> _recoverNoteDraft(
    NoteDraft draft, {
    required bool asCopy,
  }) async {
    try {
      await _desktopNoteEdits?.settleRecovery(draft);
      if (!await _refreshSavedWorkspace()) return NoteRecoveryResult.failed;
      final original = _activeNote(draft.note.id);
      final copy = _activeNote(draft.copyId);
      if (original != null && draft.matchesSaved(original) ||
          copy != null && draft.matchesSaved(copy)) {
        await _acknowledgeNoteDraft(draft);
        return NoteRecoveryResult.recovered;
      }
      final latest = await _latestNoteDraft(draft.id);
      if (latest?.version != draft.version || !mounted || _reviewSaving) {
        return NoteRecoveryResult.changed;
      }
      // The store read can yield to a local mutation, so recheck the record.
      final previous = _data;
      final current = _activeNote(draft.note.id);
      if (asCopy && _activeNote(draft.copyId) != null) {
        return NoteRecoveryResult.changed;
      }
      if (!asCopy && !draft.canApplyTo(current)) {
        return NoteRecoveryResult.conflict;
      }
      final recovered = draft.recovered(
        current: current,
        now: DateTime.now(),
        asCopy: asCopy,
      );
      await _commitReviewedData(
        previous,
        previous.copyWith(
          notes: _upsert(previous.notes, recovered, (note) => note.id),
        ),
      );
      _newDesktopNoteIds.remove(recovered.id);
      await _acknowledgeNoteDraft(draft);
      return NoteRecoveryResult.recovered;
    } on WorkspaceRevisionConflict {
      return NoteRecoveryResult.changed;
    } catch (_) {
      return NoteRecoveryResult.failed;
    }
  }

  Future<NoteRecoveryResult> _discardNoteDraft(NoteDraft draft) async {
    try {
      await _desktopNoteEdits?.settleRecovery(draft);
      final latest = await _latestNoteDraft(draft.id);
      if (latest?.version != draft.version) return NoteRecoveryResult.changed;
      final stored = (await _noteDraftStore.read()).drafts
          .where((entry) => entry.id == draft.id)
          .firstOrNull;
      if (stored != null &&
          (stored.version > draft.version ||
              !await _noteDraftStore.remove(stored))) {
        return NoteRecoveryResult.changed;
      }
      _desktopNoteEdits?.resolveRecovery(draft);
      return NoteRecoveryResult.recovered;
    } catch (_) {
      return NoteRecoveryResult.failed;
    }
  }
}
