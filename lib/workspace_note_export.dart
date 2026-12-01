part of 'main.dart';

extension _WorkspaceNoteExport on _WorkspaceState {
  Future<void> _exportNoteMarkdown(NoteItem note) async {
    final edits = _desktopNoteEdits;
    if (edits != null && !await edits.flush(note.id)) {
      if (mounted) _inform('Save the note’s changes before exporting.');
      return;
    }
    if (!mounted) return;
    final current = _activeNote(note.id);
    if (current == null) {
      _inform('The note is unavailable.');
      return;
    }
    try {
      final markdown = NoteMarkdownExport.fromNote(current);
      await _exportFile(markdown.bytes, markdown.filename, 'text/markdown');
    } on BackupExportCancelled {
      return;
    } on Object {
      if (mounted) _inform('The note could not be exported.');
    }
  }
}
