part of 'main.dart';

extension _WorkspaceFocusModes on _WorkspaceState {
  Future<FocusModeSaveResult> _saveFocusMode(
    FocusMode? original,
    FocusMode? replacement,
  ) async {
    final id = original?.id ?? replacement?.id;
    if (id == null || (replacement != null && replacement.id != id)) {
      return const FocusModeSaveResult.failed('The mode is unavailable.');
    }
    if (_reviewSaving) await _pendingSave;
    if (!mounted || _reviewSaving) {
      return const FocusModeSaveResult.failed(
        'Another change is being saved. Try again in a moment.',
      );
    }

    _setWorkspaceState(() => _reviewSaving = true);
    final operation = _pendingSave.then((_) async {
      List<FocusMode>? committed;
      try {
        if (!mounted || !_hasDurableLocalState) {
          return const FocusModeSaveResult.failed(
            'Another change in this window has not saved. Try again.',
          );
        }
        final store = _store!;
        for (var attempt = 0; attempt < 3; attempt++) {
          final head = await store.read();
          if (!mounted) {
            return const FocusModeSaveResult.failed('The editor is closed.');
          }
          final localHead = head.revision == _persistedRevision;
          final document =
              jsonDecode(head.snapshot.workspaceJson) as Map<String, Object?>;
          final profiles = _readFocusProfiles(document);
          final current = profiles.indexWhere((value) => value['id'] == id);
          final latest = current < 0
              ? null
              : FocusMode.fromJson(profiles[current]);
          if (jsonEncode(latest?.toJson()) != jsonEncode(original?.toJson())) {
            final modes = profiles.map(FocusMode.fromJson).toList();
            if (!localHead) await _loadRevision(head);
            return FocusModeSaveResult.failed(
              replacement == null
                  ? 'This mode changed. Open it again before deleting.'
                  : 'This focus mode changed since you opened it. Your changes are still here.',
              modes: modes,
            );
          }

          if (replacement == null) {
            profiles.removeAt(current);
          } else if (current < 0) {
            profiles.add(replacement.toJson());
          } else {
            profiles[current] = _applyFocusProfileEdit(
              profiles[current],
              latest!,
              replacement,
            );
          }
          document[_focusProfilesKey] = profiles;
          final modes = List<FocusMode>.unmodifiable(
            profiles.map(FocusMode.fromJson),
          );
          final calendarPreferences = _updateFocusCalendarMembership(
            document,
            modes,
            id,
            replacement,
          );

          final WorkspaceRevision saved;
          try {
            saved = await store.save(
              WorkspaceMutation.workspace(jsonEncode(document)),
              expectedRevision: head.revision,
            );
          } on WorkspaceRevisionConflict {
            continue;
          }
          committed = modes;
          if (mounted && localHead) {
            var updated = _data.withSection(_focusProfilesKey, profiles);
            if (calendarPreferences != null) {
              updated = updated.withSection(
                _calendarPreferencesKey,
                document[_calendarPreferencesKey]!,
              );
            }
            _setWorkspaceState(() {
              _persistedRevision = saved.revision;
              _savedWorkspace = updated;
              _modes = modes;
              _calendarPreferences = calendarPreferences;
              if (_focus == null) _space = null;
              _assignData(updated);
            });
            _queueReminderSync(updated);
            _refreshCalendarViews();
            _queueAutomationCalendarCheck();
            _queueTodayFit();
          } else if (mounted) {
            await _loadRevision(saved);
          }
          return FocusModeSaveResult.saved(modes);
        }
        return const FocusModeSaveResult.failed(
          'The workspace changed while saving. Try again.',
        );
      } on Object {
        if (committed case final saved?) {
          if (mounted) _inform('Mode saved. Reopen Easy to refresh the view.');
          return FocusModeSaveResult.saved(saved);
        }
        return FocusModeSaveResult.failed(
          replacement == null
              ? 'The mode could not be deleted. Try again.'
              : 'The mode could not be saved. Your changes are still here.',
        );
      } finally {
        if (mounted) _setWorkspaceState(() => _reviewSaving = false);
      }
    });
    _pendingSave = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  List<Map<String, Object?>> _readFocusProfiles(Map<String, Object?> document) {
    final raw = document[_focusProfilesKey];
    final profiles = raw == null
        ? [for (final mode in standardFocusModes()) mode.toJson()]
        : List<Map<String, Object?>>.of(
            (raw as List<Object?>).cast<Map<String, Object?>>(),
          );
    if (profiles.map((entry) => entry['id']).toSet().length !=
        profiles.length) {
      throw const FormatException('Duplicate focus ID.');
    }
    return profiles;
  }

  Map<String, Object?> _applyFocusProfileEdit(
    Map<String, Object?> saved,
    FocusMode original,
    FocusMode replacement,
  ) {
    final before = original.toJson();
    final after = replacement.toJson();
    final updated = Map.of(saved);
    for (final key in {...before.keys, ...after.keys}) {
      if (jsonEncode(before[key]) == jsonEncode(after[key])) continue;
      if (!after.containsKey(key)) {
        updated.remove(key);
      } else if (key == 'sections') {
        final known = FocusSection.values
            .map((section) => section.name)
            .toSet();
        updated[key] = [
          ...(after[key] as List<Object?>),
          for (final value in saved[key] as List<Object?>? ?? const [])
            if (!known.contains(value)) value,
        ];
      } else {
        updated[key] = after[key];
      }
    }
    return updated;
  }

  CalendarSourcePreferences? _updateFocusCalendarMembership(
    Map<String, Object?> document,
    List<FocusMode> modes,
    String id,
    FocusMode? replacement,
  ) {
    final raw = document[_calendarPreferencesKey];
    if (raw is! Map<String, Object?>) return null;
    final memberships = Map<String, Object?>.of(
      raw['memberships'] as Map<String, Object?>? ?? const {},
    );
    if (replacement == null) {
      memberships.remove(id);
    } else if (!memberships.containsKey(id)) {
      final legacy = <String>{
        for (final collection in ['tasks', 'events', 'notes'])
          for (final rawRecord in document[collection] as List<Object?>)
            if (rawRecord case {'category': final String key}) key,
        for (final mode in modes) ...?mode.categories,
        for (final mode in modes) ?mode.preferredCategory,
      };
      final settings = document[_categorySettingsKey];
      final catalog = settings is Map<String, Object?>
          ? WorkspaceCategories.fromJson(settings, legacyIds: legacy)
          : WorkspaceCategories.defaults(legacyIds: legacy);
      final categories = replacement.categories;
      memberships[id] = [
        for (final key in ['', ...catalog.labels(includeArchived: true).keys])
          if (categories == null || catalog.matches(key, categories))
            _localCalendar(key).toJson(),
      ];
    }
    final updated = {...raw, 'memberships': memberships};
    document[_calendarPreferencesKey] = updated;
    return CalendarSourcePreferences.fromJson(updated);
  }
}
