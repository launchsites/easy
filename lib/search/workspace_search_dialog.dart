import 'dart:async';

import 'package:flutter/foundation.dart' show compute, kIsWeb, setEquals;
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyUpEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import 'search_index.dart';
import 'search_models.dart';

SearchIndex _buildIndex(List<SearchDocument> documents) =>
    SearchIndex.build(documents);

Future<SearchIndex> buildSearchIndex(Iterable<SearchDocument> source) {
  if (kIsWeb) return SearchIndex.buildInSlices(source);
  final documents = source is List<SearchDocument> ? source : source.toList();
  if (documents.length <= 400) {
    var textSize = 0;
    for (final item in documents) {
      textSize += item.title.length + item.body.length;
      if (textSize >= 512 * 1024) break;
    }
    if (textSize < 512 * 1024) return Future.sync(() => _buildIndex(documents));
  }
  return compute(_buildIndex, documents, debugLabel: 'Workspace search index');
}

class WorkspaceSearchDialog extends StatefulWidget {
  const WorkspaceSearchDialog({
    required this.index,
    required this.preferences,
    this.onPreferencesChanged,
    this.onFavouriteChanged,
    this.allowedCategories,
    this.initialQuery = '',
    super.key,
  });

  final Future<SearchIndex> index;
  final SearchPreferences preferences;
  final ValueChanged<SearchPreferences>? onPreferencesChanged;
  final void Function(SearchKey key, bool selected)? onFavouriteChanged;

  /// Supply only feature-visible records to the index. This optional scope
  /// narrows visible results further without discarding saved favourites.
  final Set<String>? allowedCategories;
  final String initialQuery;

  @override
  State<WorkspaceSearchDialog> createState() => _WorkspaceSearchDialogState();
}

typedef _SearchResult = ({SearchDocument document, String snippet});
typedef _SearchSection = ({String? title, List<_SearchResult> results});
typedef _SearchRow = ({String? heading, _SearchResult? result});

class _WorkspaceSearchDialogState extends State<WorkspaceSearchDialog> {
  static const _resultCenter = ValueKey('search-results-center');

  late final _input = TextEditingController(text: widget.initialQuery);
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  final _resultKeys = <SearchKey, GlobalKey>{};
  late SearchPreferences _preferences = widget.preferences;
  late String _committedText = widget.initialQuery;
  SearchRecordKind? _kind;
  bool _onlyFavourites = false;
  bool? _filtersExpanded;
  SearchKey? _highlighted;
  SearchKey? _resultAnchor;
  Timer? _debounce;
  ({
    SearchIndex index,
    String text,
    SearchRecordKind? kind,
    bool onlyFavourites,
    SearchPreferences preferences,
  })?
  _memo;
  List<SearchHit> _hits = const [];

  @override
  void didUpdateWidget(covariant WorkspaceSearchDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.preferences, widget.preferences)) {
      _preferences = widget.preferences;
    }
    if (oldWidget.index != widget.index ||
        !setEquals(oldWidget.allowedCategories, widget.allowedCategories)) {
      _memo = null;
      _hits = const [];
      _highlighted = null;
      _resultAnchor = null;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 85), () {
      if (mounted) _commitQuery();
    });
  }

  void _commitQuery() {
    _debounce?.cancel();
    if (_input.text == _committedText) return;
    setState(() {
      _committedText = _input.text;
      _highlighted = null;
      _resultAnchor = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _changeFilters({
    required SearchRecordKind? kind,
    required bool favourites,
  }) {
    _debounce?.cancel();
    setState(() {
      _kind = kind;
      _onlyFavourites = favourites;
      _committedText = _input.text;
      _highlighted = null;
      _resultAnchor = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  WorkspaceSearchQuery _query() => WorkspaceSearchQuery(
    _committedText,
    kinds: _kind == null ? null : {_kind!},
    allowedCategories: widget.allowedCategories,
    favouritesOnly: _onlyFavourites,
  );

  List<SearchHit> _results(SearchIndex index) {
    final signature = (
      index: index,
      text: _committedText,
      kind: _kind,
      onlyFavourites: _onlyFavourites,
      preferences: _preferences,
    );
    if (_memo != signature) {
      _hits = index.search(_query(), favourites: _preferences.favourites);
      _memo = signature;
    }
    return _hits;
  }

  void _applyPreferences(SearchPreferences value) {
    setState(() => _preferences = value);
    widget.onPreferencesChanged?.call(value);
  }

  void _open(SearchDocument document) {
    if (widget.onPreferencesChanged != null) {
      _applyPreferences(_preferences.opened(document.key));
    }
    _inputFocus.unfocus();
    Navigator.pop(context, document);
  }

  List<_SearchSection> _sections(SearchIndex index) {
    if (_committedText.trim().isEmpty && _kind == null && !_onlyFavourites) {
      return [
        for (final (title, documents) in _groups(index))
          (
            title: title,
            results: [
              for (final document in documents)
                (document: document, snippet: searchSnippet(document.body)),
            ],
          ),
      ];
    }
    final hits = _results(index);
    return hits.isEmpty
        ? const []
        : [
            (
              title: null,
              results: [
                for (final hit in hits)
                  (document: hit.document, snippet: hit.snippet),
              ],
            ),
          ];
  }

  bool get _composing =>
      _input.value.isComposingRangeValid && !_input.value.composing.isCollapsed;

  void _activate(SearchIndex? index, {int step = 0}) {
    if (index == null || _composing) return;
    _commitQuery();
    final items = _sections(index)
        .expand((section) => section.results)
        .toList();
    if (items.isEmpty) return;
    final active = items.indexWhere(
      (item) => item.document.key == _highlighted,
    );
    final next = ((active < 0 ? 0 : active) + step).clamp(0, items.length - 1);
    final document = items[next].document;
    if (step == 0) {
      _open(document);
      return;
    }
    setState(() => _highlighted = document.key);
    _revealResult(document.key, step);
  }

  void _revealResult(SearchKey key, int step) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _highlighted != key) return;
      final row = _resultKeys[key]?.currentContext;
      if (row == null) {
        if (_resultAnchor == key || !_scroll.hasClients) return;
        // A lazily built row has no render object to reveal. Center the slivers
        // on it so the next layout can reveal the row at its measured height.
        setState(() => _resultAnchor = key);
        _scroll.jumpTo(0);
        _revealResult(key, step);
        return;
      }
      unawaited(
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: step > 0
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ),
      );
    });
  }

  KeyEventResult _handleKey(KeyEvent event, SearchIndex? index) {
    if (event is KeyUpEvent || _composing) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape && Navigator.canPop(context)) {
      Navigator.pop(context);
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    if (!_inputFocus.hasPrimaryFocus ||
        keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) _activate(index);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      _activate(index, step: key == LogicalKeyboardKey.arrowDown ? 1 : -1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  List<(String, List<SearchDocument>)> _groups(SearchIndex index) {
    final seen = <SearchKey>{};
    final query = _query();
    Iterable<SearchDocument> matches(Iterable<SearchKey> keys) sync* {
      for (final key in keys) {
        if (index.document(key) case final document?
            when index.includes(
                  document,
                  query,
                  favourites: _preferences.favourites,
                ) &&
                seen.add(key)) {
          yield document;
        }
      }
    }

    List<SearchDocument> from(Iterable<SearchKey> keys) =>
        matches(keys).take(12).toList();
    return [
      ('Favourites', from(_preferences.favourites)),
      ('Recent', from(_preferences.recent)),
      ('Pinned', from(index.pinnedKeys)),
    ].where((section) => section.$2.isNotEmpty).toList();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final viewport = MediaQuery.sizeOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    final compact = viewport.width < 720;
    final top = compact
        ? 10.0
        : ((viewport.height - keyboard) * .14).clamp(12.0, 118.0);
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: EdgeInsets.fromLTRB(
        compact ? 10 : 24,
        top,
        compact ? 10 : 24,
        10,
      ),
      insetAnimationDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 120),
      backgroundColor: colors.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shadowColor: colors.shadow.withAlpha(85),
      elevation: 18,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(compact ? 16 : 19),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: SizedBox(
        width: 656,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 510),
          child: LayoutBuilder(
            builder: (context, constraints) => FutureBuilder<SearchIndex>(
              future: widget.index,
              builder: (context, state) {
                final index = state.connectionState == ConnectionState.done
                    ? state.data
                    : null;
                final sections = index == null
                    ? const <_SearchSection>[]
                    : _sections(index);
                final querying =
                    _committedText.trim().isNotEmpty ||
                    _kind != null ||
                    _onlyFavourites;
                // Index readiness must not replace the controls beside the
                // focused search input while the user is entering a query.
                final canFilter = constraints.maxHeight >= 180;
                final filtersVisible =
                    canFilter && (_filtersExpanded ?? querying);
                final showResults =
                    constraints.maxHeight >= 82 &&
                    (index == null || sections.isNotEmpty || querying);
                return Focus(
                  canRequestFocus: false,
                  includeSemantics: false,
                  onKeyEvent: (_, event) => _handleKey(event, index),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        container: true,
                        explicitChildNodes: true,
                        child: _field(
                          index,
                          compact: compact,
                          filtersVisible: canFilter ? filtersVisible : null,
                        ),
                      ),
                      if (index != null && filtersVisible) _filters(index),
                      if (showResults) ...[
                        const Divider(),
                        Flexible(
                          child: switch (index) {
                            _? when sections.isNotEmpty => _resultList(
                              sections,
                            ),
                            _? => const _SearchStatus('No matching records.'),
                            null when state.hasError => const _SearchStatus(
                              'Search could not be prepared.',
                            ),
                            null => const LinearProgressIndicator(
                              minHeight: 2,
                              semanticsLabel: 'Preparing search',
                            ),
                          },
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(
    SearchIndex? index, {
    required bool compact,
    required bool? filtersVisible,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(compact ? 13 : 18, 3, 6, 3),
      child: Row(
        children: [
          Icon(
            Icons.search_rounded,
            size: compact ? 22 : 25,
            color: colors.primary,
          ),
          SizedBox(width: compact ? 11 : 14),
          Expanded(
            child: Semantics(
              container: true,
              label: 'Search workspace',
              child: TextField(
                controller: _input,
                focusNode: _inputFocus,
                autofocus: true,
                // Web autofill keeps an offscreen input attached after a search.
                autofillHints: null,
                textInputAction: TextInputAction.search,
                onChanged: _changed,
                onSubmitted: (_) => _activate(index),
                style: TextStyle(
                  color: colors.onSurface,
                  fontSize: compact ? 17 : 20,
                  fontWeight: FontWeight.w500,
                  letterSpacing: -.3,
                ),
                decoration: InputDecoration(
                  hint: const ExcludeSemantics(child: Text('Search workspace')),
                  hintStyle: TextStyle(color: colors.onSurfaceVariant),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    vertical: compact ? 13 : 16,
                  ),
                ),
              ),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: _input,
            builder: (context, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      _input.clear();
                      _commitQuery();
                      _inputFocus.requestFocus();
                    },
                    icon: Icon(
                      Icons.backspace_outlined,
                      size: 18,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
          ),
          if (filtersVisible != null)
            IconButton(
              tooltip: 'Search filters',
              isSelected: filtersVisible,
              onPressed: index == null
                  ? null
                  : () => setState(() => _filtersExpanded = !filtersVisible),
              icon: Icon(
                Icons.tune_rounded,
                size: 19,
                color: colors.onSurfaceVariant,
              ),
              selectedIcon: Icon(
                Icons.tune_rounded,
                size: 19,
                color: colors.primary,
              ),
            ),
          IconButton(
            tooltip: 'Close search',
            onPressed: () => Navigator.maybePop(context),
            icon: Icon(
              Icons.close_rounded,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _filters(SearchIndex index) {
    final colors = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 14, 7),
      child: Row(
        spacing: 5,
        children: [
          for (final (kind, label) in [
            (null, 'All'),
            for (final value in SearchRecordKind.values)
              if (index.kinds.contains(value)) (value, value.collectionLabel),
          ])
            ChoiceChip(
              label: Text(label),
              selected: _kind == kind,
              showCheckmark: false,
              selectedColor: colors.primaryContainer,
              backgroundColor: Colors.transparent,
              side: BorderSide.none,
              labelStyle: TextStyle(
                color: _kind == kind
                    ? colors.onPrimaryContainer
                    : colors.onSurfaceVariant,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              onSelected: (_) =>
                  _changeFilters(kind: kind, favourites: _onlyFavourites),
            ),
          if (_preferences.favourites.isNotEmpty || _onlyFavourites)
            FilterChip(
              label: const Text('Favourites'),
              selected: _onlyFavourites,
              showCheckmark: false,
              selectedColor: colors.primaryContainer,
              backgroundColor: Colors.transparent,
              side: BorderSide.none,
              labelStyle: TextStyle(
                color: _onlyFavourites
                    ? colors.onPrimaryContainer
                    : colors.onSurfaceVariant,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              onSelected: (value) =>
                  _changeFilters(kind: _kind, favourites: value),
            ),
        ],
      ),
    );
  }

  Widget _resultList(List<_SearchSection> sections) {
    final colors = Theme.of(context).colorScheme;
    final rows = <_SearchRow>[
      for (final section in sections) ...[
        if (section.title case final title?) (heading: title, result: null),
        for (final item in section.results) (heading: null, result: item),
      ],
    ];
    final keys = {
      for (final row in rows)
        if (row.result case final item?) item.document.key,
    };
    _resultKeys.removeWhere((key, _) => !keys.contains(key));
    final highlighted = keys.contains(_highlighted) ? _highlighted : keys.first;
    var anchor = _resultAnchor == null
        ? 0
        : rows.indexWhere((row) => row.result?.document.key == _resultAnchor);
    if (anchor < 0) anchor = 0;
    if (anchor > 0 && rows[anchor - 1].heading != null) anchor--;

    Widget buildRow(int position) {
      final row = rows[position];
      if (row.result case final item?) {
        return _record(item, highlighted: item.document.key == highlighted);
      }
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(10, 9, 10, 4),
        child: Semantics(
          header: true,
          child: Text(
            row.heading!,
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7),
      child: CustomScrollView(
        controller: _scroll,
        primary: false,
        shrinkWrap: anchor == 0,
        center: anchor == 0 ? null : _resultCenter,
        semanticChildCount: rows.length,
        slivers: [
          if (anchor > 0)
            SliverPadding(
              padding: const EdgeInsets.only(top: 5),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => buildRow(anchor - 1 - index),
                  childCount: anchor,
                  semanticIndexCallback: (widget, index) => anchor - 1 - index,
                ),
              ),
            ),
          SliverPadding(
            key: _resultCenter,
            padding: EdgeInsets.only(top: anchor == 0 ? 5 : 0, bottom: 7),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) => buildRow(anchor + index),
                childCount: rows.length - anchor,
                semanticIndexOffset: anchor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _record(_SearchResult item, {required bool highlighted}) {
    final (document: document, snippet: snippet) = item;
    final favourite = _preferences.favourites.contains(document.key);
    final colors = Theme.of(context).colorScheme;
    final labels = MaterialLocalizations.of(context);
    final description = [
      document.key.kind.label,
      if (document.categoryName ?? document.categoryId case final category?
          when category.isNotEmpty)
        category,
      if (document.date case final date?)
        labels.formatMediumDate(date.toLocal()),
    ].join(' · ');
    final metadata = TextStyle(
      color: colors.onSurfaceVariant,
      fontSize: 12,
      height: 1.28,
    );
    const radius = BorderRadius.all(Radius.circular(10));
    return Padding(
      key: _resultKeys.putIfAbsent(document.key, GlobalKey.new),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: highlighted
            ? Color.alphaBlend(
                colors.primary.withAlpha(19),
                colors.surfaceContainerLow,
              )
            : Colors.transparent,
        borderRadius: radius,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                selected: highlighted,
                child: InkWell(
                  onTap: () => _open(document),
                  borderRadius: radius,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(11, 9, 4, 9),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 10,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            _icon(document.key.kind),
                            size: 18,
                            color: colors.primary,
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 2,
                            children: [
                              Row(
                                spacing: 4,
                                children: [
                                  if (document.pinned)
                                    Icon(
                                      Icons.push_pin_outlined,
                                      size: 13,
                                      semanticLabel: 'Pinned',
                                      color: colors.onSurfaceVariant,
                                    ),
                                  Expanded(
                                    child: Text(
                                      document.title,
                                      style: TextStyle(
                                        color: colors.onSurface,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        height: 1.25,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                description,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: metadata,
                              ),
                              if (snippet.isNotEmpty)
                                Text(
                                  snippet,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: metadata,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: favourite
                  ? 'Remove from favourites'
                  : 'Add to favourites',
              isSelected: favourite,
              icon: Icon(
                Icons.star_border_rounded,
                size: 19,
                color: colors.onSurfaceVariant,
              ),
              selectedIcon: Icon(
                Icons.star_rounded,
                size: 19,
                color: colors.primary,
              ),
              onPressed: () {
                final selected = !favourite;
                _applyPreferences(
                  _preferences.withFavourite(document.key, selected),
                );
                widget.onFavouriteChanged?.call(document.key, selected);
              },
            ),
          ],
        ),
      ),
    );
  }
}

IconData _icon(SearchRecordKind kind) => switch (kind) {
  SearchRecordKind.task => Icons.check_box_outlined,
  SearchRecordKind.event => Icons.calendar_today_outlined,
  SearchRecordKind.note => Icons.description_outlined,
  SearchRecordKind.activity => Icons.timer_outlined,
  SearchRecordKind.workout => Icons.fitness_center_outlined,
  SearchRecordKind.meal => Icons.restaurant_outlined,
};

class _SearchStatus extends StatelessWidget {
  const _SearchStatus(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Text(
      text,
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontSize: 13,
      ),
    ),
  );
}
