import 'dart:convert';
import 'dart:math';

import 'note_model.dart';

const deletedNotesSection = 'deletedNotes';
final _archiveIdPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

/// The deletion identity differs from the note's identity. Undo for one
/// deletion must never affect a later deletion of the same note.
final class NoteTrashEntry {
  const NoteTrashEntry({
    required this.id,
    required this.note,
    required this.deletedAt,
  });

  factory NoteTrashEntry.capture(NoteItem note, {required DateTime at}) =>
      NoteTrashEntry(
        id: freshNoteIdentity('deletion'),
        note: note,
        deletedAt: at.toUtc(),
      );

  factory NoteTrashEntry.fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final rawTime = json['deletedAt'];
    final deletedAt = rawTime is String ? DateTime.tryParse(rawTime) : null;
    final archived = json['note'];
    if (id is! String ||
        !_archiveIdPattern.hasMatch(id) ||
        deletedAt == null ||
        !deletedAt.isUtc ||
        deletedAt.toIso8601String() != rawTime ||
        archived is! Map<String, Object?>) {
      throw const FormatException('Invalid deleted note.');
    }
    final NoteItem note;
    try {
      note = NoteItem.fromJson(archived);
    } on TypeError {
      throw const FormatException('Invalid deleted note.');
    }
    if (note.id.isEmpty) {
      throw const FormatException('Invalid deleted note identity.');
    }
    return NoteTrashEntry(id: id, note: note, deletedAt: deletedAt);
  }

  final String id;
  final NoteItem note;
  final DateTime deletedAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'deletedAt': deletedAt.toUtc().toIso8601String(),
    'note': note.toJson(),
  };
}

List<NoteTrashEntry> readNoteTrash(Object? value) {
  if (value == null) return const [];
  if (value is! List) {
    throw const FormatException('Invalid deleted notes.');
  }
  final ids = <String>{};
  final entries = <NoteTrashEntry>[];
  for (final row in value) {
    if (row is! Map<String, Object?>) {
      throw const FormatException('Invalid deleted note.');
    }
    final entry = NoteTrashEntry.fromJson(row);
    if (!ids.add(entry.id)) {
      throw const FormatException('Duplicate deleted note identity.');
    }
    entries.add(entry);
  }
  return List.unmodifiable(entries);
}

String freshNoteIdentity([String prefix = 'note']) {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  return '$prefix-${base64UrlEncode(bytes).replaceAll('=', '')}';
}
