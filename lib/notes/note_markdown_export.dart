import 'dart:convert';
import 'dart:typed_data';

import 'note_model.dart';

final _headingSyntax = RegExp(r'[\\`*_\[\]<>#!&~]');
final _filenameSyntax = RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]');
final _edgeFilename = RegExp(r'^[.\s]+|[.\s]+$');
final _whitespace = RegExp(r'\s+');
final _reservedFilename = RegExp(
  r'^(con|prn|aux|nul|conin\$|conout\$|com[1-9¹²³]|lpt[1-9¹²³])(?:\.|$)',
  caseSensitive: false,
);

final class NoteMarkdownExport {
  const NoteMarkdownExport._(this.filename, this.bytes);

  factory NoteMarkdownExport.fromNote(NoteItem note) {
    final plainTitle = note.title.trim().replaceAll(_whitespace, ' ');
    final title = plainTitle.isEmpty ? 'Untitled' : plainTitle;
    final heading = title.replaceAllMapped(
      _headingSyntax,
      (match) => '\\${match[0]}',
    );
    final document = note.body.isEmpty
        ? '# $heading\n'
        : '# $heading\n\n${note.body}';
    return NoteMarkdownExport._(
      _filename(title),
      Uint8List.fromList(utf8.encode(document)),
    );
  }

  final String filename;
  final Uint8List bytes;

  static String _filename(String title) {
    final sanitized = title
        .replaceAll(_filenameSyntax, ' ')
        .replaceAll(_whitespace, ' ')
        .replaceAll(_edgeFilename, '');
    // Limit by whole code points so the suggested name fits a 255-byte limit
    // even when each character occupies four UTF-8 bytes.
    var stem = String.fromCharCodes(sanitized.runes.take(60))
        .replaceAll(_edgeFilename, '');
    if (stem.isEmpty) stem = 'Untitled';
    if (_reservedFilename.hasMatch(stem)) stem = 'Note $stem';
    return '$stem.md';
  }
}
