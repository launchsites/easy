import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'search_models.dart';
import 'search_text.dart';

const _title = 1;
const _body = 2;
const _category = 4;
const _everyField = _title | _body | _category;
const _postingShift = 3;
const _prefixLimit = 128;
const _queryTermLimit = 32;

typedef _Term = ({String value, int fields});

typedef _Query = ({
  List<_Term> terms,
  Set<SearchRecordKind> kinds,
  bool impossible,
  int? firstDay,
  int? lastDay,
});

final _querySyntax = RegExp(
  r'(?:(title|body|category|type|date|on|before|after):)?(?:"([^"]*)"|([^\s"]+))',
  caseSensitive: false,
);

_Query _parse(String input) {
  final terms = <_Term>{};
  final kinds = <SearchRecordKind>{};
  var impossible = false;
  int? firstDay;
  int? lastDay;
  final source = input.length <= 4000 ? input : input.substring(0, 4000);
  for (final match in _querySyntax.allMatches(source)) {
    final modifier = match.group(1)?.toLowerCase();
    final value = match.group(2) ?? match.group(3) ?? '';
    if (modifier == 'type') {
      final kind = SearchRecordKind.values
          .asNameMap()[value.trim().toLowerCase()];
      if (kind == null) {
        impossible = true;
      } else {
        kinds.add(kind);
      }
      continue;
    }
    if (const {'date', 'on', 'before', 'after'}.contains(modifier)) {
      final day = _parseDay(value.trim());
      if (day == null) {
        impossible = true;
      } else {
        if (modifier != 'before') {
          final first = day + (modifier == 'after' ? 1 : 0);
          firstDay = firstDay == null ? first : math.max(firstDay, first);
        }
        if (modifier != 'after') {
          final last = day - (modifier == 'before' ? 1 : 0);
          lastDay = lastDay == null ? last : math.min(lastDay, last);
        }
      }
      continue;
    }
    if (terms.length >= _queryTermLimit) continue;
    final fields = switch (modifier) {
      'title' => _title,
      'body' => _body,
      'category' => _category,
      _ => _everyField,
    };
    for (final token in searchTokens(value)) {
      if (token.value.isNotEmpty) {
        terms.add((value: token.value, fields: fields));
      }
      if (terms.length >= _queryTermLimit) break;
    }
  }
  return (
    terms: terms.toList(),
    kinds: kinds,
    impossible:
        impossible ||
        (firstDay != null && lastDay != null && firstDay > lastDay),
    firstDay: firstDay,
    lastDay: lastDay,
  );
}

final _isoDay = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

int? _parseDay(String value) {
  final match = _isoDay.firstMatch(value);
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final date = DateTime.utc(year, month, day);
  return year > 0 && date.year == year && date.month == month && date.day == day
      ? _dayOrdinal(date)
      : null;
}

int _dayOrdinal(DateTime date) =>
    date.year * 10000 + date.month * 100 + date.day;

class SearchIndex {
  SearchIndex._(
    this._documents,
    this._keyPositions,
    this._titlePhrases,
    this._postings,
    this._vocabulary,
    this._days,
    this._dated,
    this.kinds,
    this.pinnedKeys,
  );

  factory SearchIndex.build(Iterable<SearchDocument> source) {
    final builder = _SearchIndexBuilder();
    for (final document in source) {
      builder.add(document);
    }
    for (final posting in builder.postings.entries) {
      builder.pack(posting);
    }
    return builder.finish();
  }

  /// Builds the same index while letting a browser render and handle input.
  static Future<SearchIndex> buildInSlices(
    Iterable<SearchDocument> source,
  ) async {
    final builder = _SearchIndexBuilder();
    await _indexInSlices(source, builder.add);
    await _indexInSlices(builder.postings.entries, builder.pack);
    return builder.finish();
  }

  final List<SearchDocument> _documents;
  final Map<SearchKey, int> _keyPositions;
  final List<String> _titlePhrases;
  final Map<String, Uint32List> _postings;
  final List<String> _vocabulary;
  final Int32List _days;
  final Uint32List _dated;
  final Set<SearchRecordKind> kinds;
  final List<SearchKey> pinnedKeys;

  int get documentCount => _documents.length;

  SearchDocument? document(SearchKey key) {
    final slot = _keyPositions[key];
    return slot == null ? null : _documents[slot];
  }

  bool includes(
    SearchDocument document,
    WorkspaceSearchQuery query, {
    Set<SearchKey> favourites = const {},
  }) =>
      (query.kinds?.contains(document.key.kind) ?? true) &&
      (query.allowedCategories?.contains(document.categoryId) ?? true) &&
      (!query.favouritesOnly || favourites.contains(document.key));

  List<SearchHit> search(
    WorkspaceSearchQuery query, {
    int limit = 50,
    Set<SearchKey> favourites = const {},
  }) {
    if (limit < 1) return const [];
    final maximum = math.min(limit, 100);
    final parsed = _parse(query.text);
    final firstDay = parsed.firstDay;
    final lastDay = parsed.lastDay;
    final hasDateFilter = firstDay != null || lastDay != null;
    if (parsed.impossible ||
        (parsed.terms.isEmpty &&
            parsed.kinds.isEmpty &&
            !hasDateFilter &&
            query.text.trim().isNotEmpty)) {
      return const [];
    }
    bool allowed(int slot) {
      final day = _days[slot];
      if (hasDateFilter &&
          (day == 0 ||
              (firstDay != null && day < firstDay) ||
              (lastDay != null && day > lastDay))) {
        return false;
      }
      final document = _documents[slot];
      return (parsed.kinds.isEmpty ||
              parsed.kinds.contains(document.key.kind)) &&
          includes(document, query, favourites: favourites);
    }

    final parsedTerms = parsed.terms.toList()
      ..sort(
        (a, b) => (_postings[a.value]?.length ?? 0).compareTo(
          _postings[b.value]?.length ?? 0,
        ),
      );
    final scored = parsedTerms.isEmpty
        ? null
        : _scoreTerms(parsedTerms, allowed);
    if (scored?.slots.isEmpty ?? false) return const [];

    final phrase = parsed.terms.every((term) => term.fields & _title != 0)
        ? parsed.terms.map((term) => term.value).join(' ')
        : '';
    int compare(({int slot, int score}) a, ({int slot, int score}) b) {
      final compared = b.score.compareTo(a.score);
      if (compared != 0) return compared;
      final docs = _compareDocument(_documents[a.slot], _documents[b.slot]);
      return docs != 0 ? docs : a.slot.compareTo(b.slot);
    }

    final ranking = SplayTreeSet<({int slot, int score})>(compare);
    Iterable<int> unranked() sync* {
      if (hasDateFilter) {
        final start = firstDay == null ? 0 : _findDay(firstDay);
        final end = lastDay == null ? _dated.length : _findDay(lastDay + 1);
        for (var index = start; index < end; index++) {
          final slot = _dated[index];
          if (allowed(slot)) yield slot;
        }
        return;
      }
      for (var slot = 0; slot < _documents.length; slot++) {
        if (allowed(slot)) yield slot;
      }
    }

    for (final slot in scored?.slots ?? unranked()) {
      final document = _documents[slot];
      final normalizedTitle = _titlePhrases[slot];
      var value = scored?.scores[slot] ?? 0;
      if (phrase.isNotEmpty) {
        if (normalizedTitle == phrase) {
          value += 38;
        } else if (normalizedTitle.startsWith(phrase)) {
          value += 16;
        }
      }
      if (document.pinned) value += 2;
      if (favourites.contains(document.key)) value += 2;
      final candidate = (slot: slot, score: value);
      if (ranking.length == maximum && compare(candidate, ranking.last) >= 0) {
        continue;
      }
      ranking.add(candidate);
      if (ranking.length > maximum) ranking.remove(ranking.last);
    }
    final terms = {
      for (final term in parsed.terms)
        if (term.fields & _body != 0) term.value,
    };
    return [
      for (final ranked in ranking)
        SearchHit(
          document: _documents[ranked.slot],
          score: ranked.score,
          snippet: searchSnippet(_documents[ranked.slot].body, match: terms),
        ),
    ];
  }

  int _findDay(int day) {
    var low = 0;
    var high = _dated.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_days[_dated[mid]] < day) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  ({List<int> slots, Uint16List scores}) _scoreTerms(
    List<_Term> terms,
    bool Function(int slot) allowed,
  ) {
    final firstStart = _firstVocabularyMatch(terms.first.value);
    if (firstStart == null) return (slots: const [], scores: Uint16List(0));
    final scores = Uint16List(_documents.length);
    final matches = Uint16List(_documents.length);
    var slots = <int>[];
    for (final (position, term) in terms.indexed) {
      final first = position == 0;
      final prior = slots;
      slots = <int>[];
      for (final key in _matchingTermKeys(
        term.value,
        first ? firstStart : null,
      )) {
        final postings = _postings[key]!;
        final bonus = key == term.value ? 5 : 1;
        void score(int slot, int packed) {
          final fields = packed & _everyField & term.fields;
          if (fields == 0) return;
          final previous = matches[slot];
          if (previous == 0) slots.add(slot);
          final candidate = _fieldScore(fields) + bonus;
          if (candidate > previous) matches[slot] = candidate;
        }

        if (!first && prior.length * 18 < postings.length) {
          for (final slot in prior) {
            final value = _findPosting(postings, slot);
            if (value != null) score(slot, value);
          }
        } else {
          for (final value in postings) {
            final slot = value >> _postingShift;
            if (first ? allowed(slot) : scores[slot] != 0) score(slot, value);
          }
        }
      }
      if (slots.isEmpty) break;
      for (final slot in prior) {
        if (matches[slot] == 0) scores[slot] = 0;
      }
      for (final slot in slots) {
        scores[slot] += matches[slot];
        matches[slot] = 0;
      }
    }
    return (slots: slots, scores: scores);
  }

  int? _firstVocabularyMatch(String prefix) {
    var start = 0;
    var end = _vocabulary.length;
    while (start < end) {
      final middle = (start + end) ~/ 2;
      if (_vocabulary[middle].compareTo(prefix) < 0) {
        start = middle + 1;
      } else {
        end = middle;
      }
    }
    return start < _vocabulary.length && _vocabulary[start].startsWith(prefix)
        ? start
        : null;
  }

  Iterable<String> _matchingTermKeys(String prefix, int? start) sync* {
    final first = start ?? _firstVocabularyMatch(prefix);
    if (first == null) return;
    final end = math.min(_vocabulary.length, first + _prefixLimit);
    for (var index = first; index < end; index++) {
      final key = _vocabulary[index];
      if (!key.startsWith(prefix)) break;
      yield key;
    }
  }
}

class _SearchIndexBuilder {
  final documents = <SearchDocument>[];
  final positions = <SearchKey, int>{};
  final titles = <String>[];
  final postings = <String, List<int>>{};
  final packed = <String, Uint32List>{};
  final kinds = <SearchRecordKind>{};
  final pinned = <SearchKey>[];
  final days = <int>[];
  final dated = <int>[];

  void add(SearchDocument document) {
    if (positions.containsKey(document.key)) return;
    final index = documents.length;
    documents.add(document);
    final date = document.date?.toLocal();
    final ordinal = date != null && date.year >= 1 && date.year <= 9999
        ? _dayOrdinal(date)
        : 0;
    days.add(ordinal);
    if (ordinal != 0) dated.add(index);
    positions[document.key] = index;
    kinds.add(document.key.kind);
    if (document.pinned) pinned.add(document.key);

    final titleTerms = searchTokens(document.title)
        .map((token) => token.value)
        .toList();
    titles.add(titleTerms.join(' '));
    final fields = <String, int>{
      for (final token in titleTerms)
        if (token.isNotEmpty) token: _title,
    };
    void indexText(String value, int flag) {
      for (final token in searchTokens(value)) {
        final key = token.value;
        if (key.isNotEmpty) fields[key] = (fields[key] ?? 0) | flag;
      }
    }

    indexText(document.body, _body);
    if (document.categoryId case final value?) indexText(value, _category);
    if (document.categoryName case final value?) indexText(value, _category);
    for (final term in fields.entries) {
      (postings[term.key] ??= []).add((index << _postingShift) | term.value);
    }
  }

  void pack(MapEntry<String, List<int>> posting) {
    packed[posting.key] = Uint32List.fromList(posting.value);
  }

  SearchIndex finish() {
    pinned.sort(
      (a, b) =>
          _compareDocument(documents[positions[a]!], documents[positions[b]!]),
    );
    dated.sort((a, b) => days[a].compareTo(days[b]));
    // These collections belong to this builder and are never revised again.
    return SearchIndex._(
      UnmodifiableListView(documents),
      UnmodifiableMapView(positions),
      UnmodifiableListView(titles),
      UnmodifiableMapView(packed),
      UnmodifiableListView(packed.keys.toList()..sort()),
      Int32List.fromList(days),
      Uint32List.fromList(dated),
      UnmodifiableSetView(kinds),
      UnmodifiableListView(pinned),
    );
  }
}

Future<void> _indexInSlices<T>(Iterable<T> source, void Function(T) add) async {
  final elapsed = Stopwatch()..start();
  for (final item in source) {
    add(item);
    if (elapsed.elapsedMilliseconds >= 6) {
      await Future<void>.delayed(Duration.zero);
      elapsed.reset();
    }
  }
}

int? _findPosting(Uint32List postings, int slot) {
  var start = 0;
  var end = postings.length;
  while (start < end) {
    final middle = (start + end) ~/ 2;
    final value = postings[middle];
    final candidate = value >> _postingShift;
    if (candidate == slot) return value;
    if (candidate < slot) {
      start = middle + 1;
    } else {
      end = middle;
    }
  }
  return null;
}

int _fieldScore(int flags) => switch (flags) {
  int value when value & _title != 0 => 15,
  int value when value & _category != 0 => 8,
  _ => 4,
};

int _compareDocument(SearchDocument first, SearchDocument second) {
  final a = first.date;
  final b = second.date;
  if (a != null && b != null) {
    final compared = b.compareTo(a);
    if (compared != 0) return compared;
  } else if ((a == null) != (b == null)) {
    return a == null ? 1 : -1;
  }
  final kind = first.key.kind.index.compareTo(second.key.kind.index);
  return kind == 0 ? first.key.id.compareTo(second.key.id) : kind;
}

String searchSnippet(String body, {Set<String> match = const {}}) {
  if (body.isEmpty) return '';
  const length = 156;
  const scan = 12000;
  var first = 0;
  if (match.isNotEmpty) {
    final window = body.length > scan
        ? body.substring(0, _safeEnd(body, scan))
        : body;
    for (final token in searchTokens(window)) {
      if (match.any((term) => token.value.startsWith(term))) {
        first = math.max(0, token.start - 44);
        break;
      }
    }
  }
  if (first > 0) {
    final code = body.codeUnitAt(first);
    if (code >= 0xdc00 && code <= 0xdfff) first++;
  }
  final last = _safeEnd(body, math.min(body.length, first + length));
  final content = body
      .substring(first, last)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (content.isEmpty) return '';
  return '${first == 0 ? '' : '…'}$content${last == body.length ? '' : '…'}';
}

int _safeEnd(String value, int end) {
  if (end < value.length && end > 0) {
    final last = value.codeUnitAt(end - 1);
    if (last >= 0xd800 && last <= 0xdbff) return end - 1;
  }
  return end;
}
