part of 'main.dart';

typedef _SearchNoteSource = ({List<NoteItem> records, int? revision});

List<NoteItem> _decodeSearchNotes(String workspaceJson) =>
    WorkspaceData.decode(workspaceJson).notes;

Future<List<NoteItem>> _searchNotesAt(WorkspaceRevision revision) async {
  final json = revision.snapshot.workspaceJson;
  return json.length > 256 * 1024
      ? compute(_decodeSearchNotes, json)
      : _decodeSearchNotes(json);
}

NoteItem? _findSearchNote(List<NoteItem> notes, String id) =>
    notes.where((note) => note.id == id && !note.archived).firstOrNull;

extension _WorkspaceSearch on _WorkspaceState {
  Future<SearchPreferences> _readSearchPreferences() async {
    await _searchPreferenceWrites;
    try {
      final current = await SearchPreferencesStore(_legacyPreferences).read();
      _searchPreferences = Future.value(current);
      return current;
    } catch (_) {
      // Keep the in-memory preferences if storage is unavailable.
      return await _searchPreferences ?? SearchPreferences();
    }
  }

  void _updateSearchPreferences(
    SearchPreferences Function(SearchPreferences) apply,
  ) {
    final previous = _searchPreferences;
    final updated = _searchPreferenceWrites.then((_) async {
      try {
        return await SearchPreferencesStore(_legacyPreferences).update(apply);
      } catch (_) {
        return apply(await previous ?? SearchPreferences());
      }
    });
    _searchPreferences = updated;
    _searchPreferenceWrites = updated.then<void>((_) {});
  }

  void _recordSearchResult(SearchKey key) =>
      _updateSearchPreferences((current) => current.opened(key));

  Iterable<CalendarEvent> _searchableEvents() sync* {
    yield* _standaloneEvents(_data.events);
    for (final row in _internalFeed.events) {
      yield row.event;
    }
    final permitted = _selectedCalendars.toSet();
    for (final row in _icsFeed.events) {
      if (permitted.contains(row.calendar)) yield row.event;
    }
    if (_allows(EasyFeature.externalCalendars) &&
        _appleFeed.hasVerifiedAccess) {
      for (final entry in _appleFeed.events) {
        if (permitted.contains(entry.id.calendar)) yield _fromApple(entry);
      }
    }
  }

  List<ActivityRecord> _searchableActivities() {
    if (!_allows(EasyFeature.activity)) return const [];
    final source = _data.sections[_activitiesKey];
    if (identical(source, _searchActivitySource)) return _searchActivities;
    _searchActivitySource = source;
    try {
      _searchActivities = _activityData().records;
    } catch (_) {
      _searchActivities = const [];
    }
    return _searchActivities;
  }

  Iterable<GymSession> _searchableWorkouts() => _allows(EasyFeature.workouts)
      ? (_gymSessions ?? const <GymSession>[]).where(
          (session) => session.finished,
        )
      : const [];

  List<NutritionMeal> _searchableMeals() {
    if (!_allows(EasyFeature.nutrition)) return const [];
    try {
      return _nutritionData().meals.where((meal) => !meal.draft).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<_SearchNoteSource?> _searchNoteSource() async {
    try {
      final revision = await _store!.read();
      if (revision.revision <= (_persistedRevision ?? -1)) {
        return (records: _data.notes, revision: null);
      }
      final notes = await _searchNotesAt(revision);
      if (revision.revision <= (_persistedRevision ?? -1)) {
        return (records: _data.notes, revision: null);
      }
      return (records: notes, revision: revision.revision);
    } on Object {
      return null;
    }
  }

  Future<SearchIndex> _workspaceSearchIndex(_SearchNoteSource notes) {
    final tasks = _workspaceTasks;
    final catalog = _catalog;
    final activities = _searchableActivities();
    final revision = (
      tasks,
      _data.events,
      notes.revision ?? notes.records,
      _features.value,
      _calendarPreferences,
      _appleFeed.hasVerifiedAccess,
      _appleFeed.events,
      _icsFeed.events,
      _internalFeed.events,
      catalog,
      activities,
      _gymSessions,
      _data.sections[_nutritionKey],
    );
    if (_searchIndex case final existing?
        when revision == _searchIndexRevision) {
      return existing;
    }
    _searchIndexRevision = revision;
    String? categoryName(String? category) =>
        category == null ? null : catalog.pathLabelFor(category);

    final events = _searchableEvents().toList(growable: false);
    final documents = <Iterable<SearchDocument>>[
      tasks.map(
        (task) => SearchDocument(
          key: SearchKey(SearchRecordKind.task, task.id),
          title: task.title,
          body: task.notes ?? '',
          categoryId: catalog.canonicalId(task.category),
          categoryName: categoryName(task.category),
          date: task.dueAt ?? task.date,
        ),
      ),
      events.map(
        (event) => SearchDocument(
          key: SearchKey(SearchRecordKind.event, event.id),
          title: event.title,
          body: [event.location, event.description].nonNulls.join('\n'),
          categoryId: catalog.canonicalId(event.category),
          categoryName: event.sourceLabel ?? categoryName(event.category),
          date: event.start,
        ),
      ),
      notes.records
          .where((note) => !note.archived)
          .map(
            (note) => SearchDocument(
              key: SearchKey(SearchRecordKind.note, note.id),
              title: note.title,
              body: [note.body, ?note.folder, ...note.tags].join('\n'),
              categoryId: catalog.canonicalId(note.category),
              categoryName: categoryName(note.category),
              date: note.updated,
              pinned: note.pinned,
            ),
          ),
      activities.map(
        (activity) => SearchDocument(
          key: SearchKey(SearchRecordKind.activity, activity.id),
          title: activity.title,
          body: [
            ?activity.target?.title,
            for (final step in activity.steps) step.title,
          ].join('\n'),
          categoryId: catalog.canonicalId(activity.category),
          categoryName: categoryName(activity.category),
          date: activity.time,
        ),
      ),
      _searchableWorkouts().map(
        (session) => SearchDocument(
          key: SearchKey(
            SearchRecordKind.workout,
            session.startedAt.toUtc().toIso8601String(),
          ),
          title: session.workoutTitle,
          body: {
            for (final exercise in session.exercises) exercise.name,
            for (final entry in session.entries) entry.title,
          }.join('\n'),
          date: session.startedAt,
        ),
      ),
      _searchableMeals().map(
        (meal) => SearchDocument(
          key: SearchKey(SearchRecordKind.meal, meal.id),
          title: meal.name,
          body: meal.portions
              .map((portion) => portion.food.name)
              .toSet()
              .join('\n'),
          date: meal.eatenAt,
        ),
      ),
    ].expand((group) => group);
    return _searchIndex = buildSearchIndex(documents);
  }

  Future<void> _search() async {
    if (_searchOpen || _loading || _reviewSaving) return;
    _searchOpen = true;
    try {
      final preferences = await _readSearchPreferences();
      final notes = await _searchNoteSource();
      if (!mounted || _reviewSaving) return;
      if (notes == null) {
        _inform('The saved workspace could not be checked.');
        return;
      }
      final reduceMotion =
          MediaQuery.disableAnimationsOf(context) ||
          MediaQuery.reduceMotionOf(context);
      final found = await showDialog<SearchDocument>(
        context: context,
        barrierColor: Theme.of(context).colorScheme.shadow.withAlpha(48),
        animationStyle: reduceMotion
            ? AnimationStyle.noAnimation
            : const AnimationStyle(
                duration: Duration(milliseconds: 170),
                reverseDuration: Duration(milliseconds: 120),
              ),
        builder: (_) => ListenableBuilder(
          listenable: _appleFeed,
          builder: (context, _) => WorkspaceSearchDialog(
            index: _workspaceSearchIndex(notes),
            preferences: preferences,
            onFavouriteChanged: (key, selected) => _updateSearchPreferences(
              (current) => current.withFavourite(key, selected),
            ),
          ),
        ),
      );
      if (found == null || !mounted || _reviewSaving) return;
      await _openSearchResult(found.key);
    } finally {
      _searchOpen = false;
    }
  }

  Future<bool> _checkSavedSearchResult(SearchKey key) async {
    try {
      final revision = await _store!.read();
      if (!mounted || _reviewSaving) return false;
      if (revision.revision <= (_persistedRevision ?? -1)) return true;

      // Returning from an unavailable result should leave the editor in place.
      if (key.kind == SearchRecordKind.note) {
        final notes = await _searchNotesAt(revision);
        if (!mounted || _reviewSaving) return false;
        if (_findSearchNote(notes, key.id) == null) {
          _inform('This result is no longer available.');
          return false;
        }
      }

      // Only navigation may install a newer workspace and replace the editor.
      if (await _desktopNoteEdits?.checkpointPending() == false ||
          await _activeNoteDraft?.ensurePersisted() == false) {
        if (mounted) {
          _inform('Save your note draft before opening this result.');
        }
        return false;
      }
      if (await _refreshSavedWorkspace()) return true;
    } on Object {
      // A failed durable read cannot authorize navigation from an old index.
    }
    if (mounted) _inform('The saved workspace could not be checked.');
    return false;
  }

  Future<void> _openSearchResult(SearchKey key) async {
    if (!await _checkSavedSearchResult(key) || !mounted || _reviewSaving) {
      return;
    }
    if (key.kind == SearchRecordKind.workout) {
      final session = _searchableWorkouts()
          .where(
            (session) => session.startedAt.toUtc().toIso8601String() == key.id,
          )
          .firstOrNull;
      if (session == null) {
        _inform('This workout is no longer available.');
      } else {
        _openGymHistorySession(Navigator.of(context), session);
        _recordSearchResult(key);
      }
      return;
    }
    if (key.kind == SearchRecordKind.meal) {
      if (_searchableMeals().any((meal) => meal.id == key.id)) {
        _openNutrition(initialMealId: key.id);
        _recordSearchResult(key);
      } else {
        _inform('This meal is no longer available.');
      }
      return;
    }
    if (key.kind == SearchRecordKind.activity) {
      if (_searchableActivities().any((activity) => activity.id == key.id)) {
        _openActivities(initialRecordId: key.id);
        _recordSearchResult(key);
      } else {
        _inform('This activity is no longer available.');
      }
      return;
    }
    final (record, destination) = switch (key.kind) {
      SearchRecordKind.task => (
        _workspaceTasks.where((task) => task.id == key.id).firstOrNull,
        _Destination.tasks,
      ),
      SearchRecordKind.event => (
        _searchableEvents().where((event) => event.id == key.id).firstOrNull,
        _Destination.calendar,
      ),
      SearchRecordKind.note => (
        _findSearchNote(_data.notes, key.id),
        _Destination.notes,
      ),
      _ => (null, _Destination.today),
    };
    if (record == null) {
      _inform('This result is no longer available.');
      return;
    }
    if (!await _navigate(destination) || !mounted) return;
    if (record is CalendarEvent) _changeDate(record.start);
    _recordSearchResult(key);
    await _openRecord(record);
  }
}
