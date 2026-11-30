import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'note_model.dart';
import 'src/note_draft_storage.dart';
import 'src/open_draft_preferences.dart' as preference;
import 'src/open_draft_preferences.dart'
    if (dart.library.io) 'src/open_draft_native.dart'
    if (dart.library.js_interop) 'src/open_draft_browser.dart'
    as platform;

enum NoteDraftKind { content, complete }

enum NoteEditSaveResult { saved, conflict, failed }

final class NoteEditPersistence {
  const NoteEditPersistence({required this.checkpoint, required this.save});

  final Future<bool> Function(NoteItem note) checkpoint;
  final Future<NoteEditSaveResult> Function(
    NoteItem note, {
    required bool asCopy,
  })
  save;
}

final _draftIdPattern = RegExp(r'^[0-9a-f]{32}$');
final _digestPattern = RegExp(r'^[0-9a-f]{64}$');
final _random = Random.secure();

String _newDraftId() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

/// A recovery checkpoint. The base digest lets a draft be applied to precisely
/// the version it came from without storing a second copy of the original text.
final class NoteDraft {
  const NoteDraft._({
    required this.id,
    required this.version,
    required this.kind,
    required this.base,
    required this.note,
    required this.editedAt,
  });

  factory NoteDraft.decode(String value) {
    final json = jsonDecode(value);
    if (json is! Map<String, dynamic> || json['schema'] != 1) {
      throw const FormatException('Unsupported note draft.');
    }
    final id = json['id'];
    final version = json['version'];
    final kind = NoteDraftKind.values.asNameMap()[json['kind']];
    final note = json['note'];
    final base = json['base'];
    final time = json['editedAt'];
    if (id is! String ||
        !_draftIdPattern.hasMatch(id) ||
        version is! int ||
        version < 1 ||
        kind == null ||
        note is! Map<String, dynamic> ||
        (base != null && (base is! String || !_digestPattern.hasMatch(base))) ||
        time is! String) {
      throw const FormatException('Invalid note draft.');
    }
    final record = NoteItem.fromJson(note);
    if (record.id.isEmpty) throw const FormatException('Invalid note ID.');
    return NoteDraft._(
      id: id,
      version: version,
      kind: kind,
      base: base as String?,
      note: record,
      editedAt: DateTime.parse(time).toUtc(),
    );
  }

  final String id;
  final int version;
  final NoteDraftKind kind;
  final String? base;
  final NoteItem note;
  final DateTime editedAt;

  String get copyId => 'note-recovered-$id-$version';

  String encode() => jsonEncode({
    'schema': 1,
    'id': id,
    'version': version,
    'kind': kind.name,
    'base': base,
    'note': note.toJson(),
    'editedAt': editedAt.toUtc().toIso8601String(),
  });

  bool canApplyTo(NoteItem? current) =>
      (current == null || current.id == note.id) &&
      (current == null ? base == null : fingerprint(kind, current) == base);

  bool matchesSaved(NoteItem current) {
    if (current.id != note.id && current.id != copyId) return false;
    return fingerprint(kind, current) == fingerprint(kind, _normalised(note));
  }

  /// Valid after [canApplyTo] or when the user explicitly chooses a copy.
  NoteItem recovered({
    required NoteItem? current,
    required DateTime now,
    bool asCopy = false,
  }) {
    final source = !asCopy && kind == NoteDraftKind.content
        ? current ?? note
        : note;
    return (asCopy ? source.withId(copyId) : source).withContent(
      title: _title(note.title),
      body: note.body,
      updated: now,
    );
  }

  static String fingerprint(NoteDraftKind kind, NoteItem note) {
    final fields = switch (kind) {
      NoteDraftKind.content => [note.title, note.body],
      NoteDraftKind.complete =>
        note.toJson()
          ..remove('updated')
          ..remove('id'),
    };
    return sha256.convert(utf8.encode(jsonEncode(fields))).toString();
  }

  static NoteItem _normalised(NoteItem note) =>
      note.withContent(title: _title(note.title), body: note.body);

  static String _title(String value) =>
      value.trim().isEmpty ? 'Untitled' : value.trim();
}

final class NoteDraftRead {
  const NoteDraftRead({required this.drafts, required this.damaged});

  final List<NoteDraft> drafts;
  final int damaged;
}

abstract interface class NoteDraftStore {
  Future<void> write(NoteDraft draft);
  Future<NoteDraftRead> read();
  Future<bool> remove(NoteDraft draft);
}

NoteDraftStore openNoteDraftStore(
  SharedPreferencesAsync preferences, {
  bool usePreferences = false,
}) => _LocalNoteDraftStore(
  usePreferences
      ? preference.openDraftStorage(preferences)
      : platform.openDraftStorage(preferences),
);

final class _LocalNoteDraftStore implements NoteDraftStore {
  const _LocalNoteDraftStore(this._storage);

  static const _prefix = 'easy.note-draft.v1.';
  final NoteDraftStorage _storage;

  @override
  Future<void> write(NoteDraft draft) =>
      _storage.write('$_prefix${draft.id}', draft.encode());

  @override
  Future<NoteDraftRead> read() async {
    final stored = await _storage.read(_prefix);
    final drafts = <NoteDraft>[];
    var damaged = 0;
    for (final entry in stored.entries) {
      try {
        final draft = NoteDraft.decode(entry.value);
        if (entry.key != '$_prefix${draft.id}') {
          throw const FormatException('Unmatched note draft key.');
        }
        drafts.add(draft);
      } catch (_) {
        damaged++;
      }
    }
    drafts.sort((a, b) => b.editedAt.compareTo(a.editedAt));
    return NoteDraftRead(drafts: List.unmodifiable(drafts), damaged: damaged);
  }

  @override
  Future<bool> remove(NoteDraft draft) =>
      _storage.removeIfEqual('$_prefix${draft.id}', draft.encode());
}

/// Tracks one uncommitted editor stream. The browser write starts immediately,
/// while the preference adapter serializes the equivalent native operations.
final class NoteDraftWriter {
  NoteDraftWriter(this.store, this.kind, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final NoteDraftStore store;
  final NoteDraftKind kind;
  final DateTime Function() _clock;
  final String _id = _newDraftId();
  int _version = 0;
  NoteDraft? _current;
  Future<bool> _pending = Future.value(true);
  bool _persisted = false;

  NoteDraft? get current => _current;

  Future<bool> checkpoint(NoteItem note, {required String? base}) {
    final draft = NoteDraft._(
      id: _id,
      version: ++_version,
      kind: kind,
      base: base,
      note: note,
      editedAt: _clock().toUtc(),
    );
    _current = draft;
    _persisted = false;
    return _write(draft);
  }

  Future<bool> _write(NoteDraft draft) {
    return _pending = Future.sync(() => store.write(draft)).then((_) {
      if (identical(_current, draft)) _persisted = true;
      return true;
    }, onError: (Object _) => false);
  }

  Future<bool> ensurePersisted() async {
    while (true) {
      final current = _current;
      if (current == null || _persisted) return true;
      if (await _pending && identical(current, _current)) return true;
      if (!identical(current, _current)) continue;
      final saved = await _write(current);
      if (identical(current, _current)) return saved;
    }
  }

  /// Clearing the acknowledged version cannot remove a later keystroke.
  Future<bool> acknowledge(NoteDraft? draft) async {
    if (draft == null) return true;
    try {
      return await _removeVersion(draft);
    } catch (_) {
      return false;
    } finally {
      _clearIfCurrent(draft);
    }
  }

  /// An explicit discard also clears a retained earlier checkpoint when the
  /// latest write failed. If removal fails the draft remains available to retry.
  Future<bool> discard() async {
    final draft = _current;
    if (draft == null) return true;
    try {
      final removed = await _removeVersion(draft);
      if (removed) _clearIfCurrent(draft);
      return removed;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _removeVersion(NoteDraft draft) async {
    if (await store.remove(draft)) return true;
    if (!identical(_current, draft)) return false;
    final stored = (await store.read()).drafts
        .where((value) => value.id == draft.id)
        .firstOrNull;
    if (stored == null) return true;
    if (stored.version >= draft.version || !identical(_current, draft)) {
      return false;
    }
    return store.remove(stored);
  }

  void _clearIfCurrent(NoteDraft draft) {
    if (!identical(_current, draft)) return;
    _current = null;
    _persisted = false;
  }
}
