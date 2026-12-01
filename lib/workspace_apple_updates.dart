part of 'main.dart';

enum _AppleRecordAction {
  copy('Copy to Apple Calendar'),
  update('Update Apple copy'),
  recover('Save calendar link');

  const _AppleRecordAction(this.label);
  final String label;
}

final class _PendingAppleReceipt {
  _PendingAppleReceipt(this.receipt, this.previousLink, CalendarEvent event)
    : source = workspaceEventJson(event);

  final EventKitCopyReceipt receipt;
  final Object? previousLink;
  final Map<String, Object?> source;

  bool acceptsLink(Object? link) =>
      _sameAppleFields(link, previousLink) ||
      _sameAppleFields(link, _appleReceiptLink(receipt));
}

Map<String, Object?> _appleReceiptLink(EventKitCopyReceipt receipt) => {
  ...receipt.id.calendar.toJson(),
  'eventId': receipt.id.eventId,
  'revision': ?receipt.revision,
};

Object? _savedAppleLink(Map<String, Object?> workspace, String id) {
  final links = workspace[_appleCopiesKey];
  if (links == null) return null;
  if (links is! Map<String, Object?>) {
    throw const FormatException('Invalid Apple Calendar links.');
  }
  return links[id];
}

bool _sameAppleFields(Object? first, Object? second) =>
    first == second ||
    (first is Map<String, Object?> &&
        second is Map<String, Object?> &&
        first.length == second.length &&
        first.entries.every(
          (entry) =>
              second.containsKey(entry.key) && second[entry.key] == entry.value,
        ));

Map<String, Object?>? _savedAppleEvent(
  Map<String, Object?> workspace,
  String id,
) => (workspace['events'] as List)
    .whereType<Map<String, Object?>>()
    .where((record) => record['id'] == id)
    .singleOrNull;

bool _appleSourceMatches(
  Map<String, Object?> workspace,
  String id,
  Map<String, Object?> expected,
) {
  final record = _savedAppleEvent(workspace, id);
  if (record == null) return false;
  final series = workspace[_recurringEventsKey] as List?;
  if (series?.any((row) => (row as Map)['id'] == id) ?? false) return false;
  final event = WorkspaceData.decode(
    jsonEncode({
      'events': [record],
      'tasks': [],
      'notes': [],
    }),
  ).events.single;
  return _sameAppleFields(workspaceEventJson(event), expected);
}

bool _appleReviewMatchesSnapshot(
  ({String raw, String id, Map<String, Object?> event, Object? link}) review,
) {
  final workspace = jsonDecode(review.raw) as Map<String, Object?>;
  final features = workspace[_featuresKey];
  if (features != null &&
      !FeaturePreferences.fromJson(features as Map<String, Object?>)
          .allows(EasyFeature.externalCalendars)) {
    return false;
  }
  return _sameAppleFields(_savedAppleLink(workspace, review.id), review.link) &&
      _appleSourceMatches(workspace, review.id, review.event);
}

({String? workspaceJson})? _appleLinkInSnapshot(
  ({String raw, String id, _PendingAppleReceipt pending}) input,
) {
  final workspace = jsonDecode(input.raw) as Map<String, Object?>;
  final link = _savedAppleLink(workspace, input.id);
  if (!input.pending.acceptsLink(link) ||
      !_appleSourceMatches(workspace, input.id, input.pending.source)) {
    return null;
  }
  final target = _appleReceiptLink(input.pending.receipt);
  if (_sameAppleFields(link, target)) return (workspaceJson: null);
  workspace[_appleCopiesKey] = {
    ...?workspace[_appleCopiesKey] as Map<String, Object?>?,
    input.id: target,
  };
  return (workspaceJson: jsonEncode(workspace));
}

extension _WorkspaceAppleUpdates on _WorkspaceState {
  _AppleRecordAction? _appleActionFor(Object? record) => switch (record) {
    CalendarEvent event when _canRecoverAppleCopy(event) =>
      _AppleRecordAction.recover,
    CalendarEvent event when _canUpdateAppleCopy(event) =>
      _AppleRecordAction.update,
    CalendarEvent event when _canCopyToApple(event) => _AppleRecordAction.copy,
    _ => null,
  };

  Future<bool> _verifyAppleReviewedSource(
    CalendarEvent event,
    bool Function() stillAllowed,
  ) async {
    final previous = _data;
    final pending = _pendingSave;
    final selection = _inspected;
    final destination = _destination;
    bool canSend() =>
        mounted &&
        !_reviewSaving &&
        identical(_data, previous) &&
        identical(_pendingSave, pending) &&
        _destination == destination &&
        identical(_inspected, selection) &&
        ModalRoute.isCurrentOf(context) == true &&
        stillAllowed() &&
        identical(
          _data.events.where((item) => item.id == event.id).singleOrNull,
          event,
        );

    const timeout = Duration(seconds: 5);
    try {
      await pending.timeout(timeout);
      final revision = _persistedRevision;
      if (revision == null || !canSend()) return false;
      final head = await _store!.read().timeout(timeout);
      if (!canSend() || head.revision < revision) return false;
      if (head.revision == revision && identical(previous, _savedWorkspace)) {
        return true;
      }
      final input = (
        raw: head.snapshot.workspaceJson,
        id: event.id,
        event: workspaceEventJson(event),
        link: _savedAppleLink(previous.sections, event.id),
      );
      final verified = input.raw.length > 256 * 1024
          ? await compute(_appleReviewMatchesSnapshot, input).timeout(timeout)
          : _appleReviewMatchesSnapshot(input);
      return verified && canSend();
    } catch (_) {
      return false;
    }
  }

  void _reportUnverifiedAppleSource() => _inform(
    'The saved event could not be verified. Reopen Easy to review the current event.',
  );

  Future<void> _appleRecordAction(
    CalendarEvent event,
    _AppleRecordAction action,
  ) => switch (action) {
    _AppleRecordAction.copy => _copyToApple(event),
    _AppleRecordAction.update => _updateAppleCopy(event),
    _AppleRecordAction.recover => _recoverAppleCopy(event),
  };

  String? _appleCopyVersionFor(String localId) {
    if (_unsavedAppleCopies[localId] case final pending?) {
      return pending.receipt.revision;
    }
    final raw = _data.sections[_appleCopiesKey];
    if (raw is! Map<String, Object?>) return null;
    final entry = raw[localId];
    final version = entry is Map<String, Object?> ? entry['revision'] : null;
    return version is String && _appleCopyVersionFormat.hasMatch(version)
        ? version
        : null;
  }

  bool _canUpdateAppleCopy(Object? record) =>
      record is CalendarEvent &&
      !record.isReadOnly &&
      record.recurringSeriesId == null &&
      !_eventSeriesIds.contains(record.id) &&
      widget.calendarAdapter.isAvailable &&
      _allows(EasyFeature.externalCalendars) &&
      _appleCopyFor(record.id) != null &&
      _appleCopyVersionFor(record.id) != null &&
      !_unsavedAppleCopies.containsKey(record.id);

  bool _canRecoverAppleCopy(Object? record) =>
      record is CalendarEvent && _unsavedAppleCopies.containsKey(record.id);

  Future<void> _persistAppleReceipt(
    String id,
    _PendingAppleReceipt pending, {
    String? workspaceJson,
  }) async {
    _unsavedAppleCopies[id] = pending;
    _appleCopyRevision++;
    final previous = _data;
    final source = previous.events.where((item) => item.id == id).singleOrNull;
    if (source == null ||
        _eventSeriesIds.contains(id) ||
        !_sameAppleFields(workspaceEventJson(source), pending.source) ||
        !pending.acceptsLink(_savedAppleLink(previous.sections, id))) {
      throw StateError('The saved Apple Calendar link changed.');
    }
    final raw = previous.sections[_appleCopiesKey];
    final copies = <String, Object?>{
      if (raw is Map<String, Object?>) ...raw,
      id: _appleReceiptLink(pending.receipt),
    };
    await _commitReviewedData(
      previous,
      previous.withSection(_appleCopiesKey, copies),
      workspaceJson: workspaceJson,
    );
    if (identical(_unsavedAppleCopies[id], pending)) {
      _unsavedAppleCopies.remove(id);
    }
  }

  Future<({int revision, String? workspaceJson})?> _rebaseAppleReceipt(
    CalendarEvent event,
    _PendingAppleReceipt pending,
  ) async {
    final before = _data;
    final revision = _persistedRevision;
    final selection = _inspected;
    final destination = _destination;
    final receiptRevision = _appleCopyRevision;
    final pendingSave = _pendingSave;
    bool stillRecovering() =>
        mounted &&
        !_reviewSaving &&
        _destination == destination &&
        identical(_inspected, selection) &&
        identical(_data, before) &&
        _persistedRevision == revision &&
        _appleCopyRevision == receiptRevision &&
        identical(_pendingSave, pendingSave);
    bool canInstall() =>
        stillRecovering() &&
        ModalRoute.isCurrentOf(context) == true &&
        identical(_savedWorkspace, before) &&
        _activeNoteDraft == null &&
        (_desktopNoteEdits?.pendingRecovery.isEmpty ?? true) &&
        identical(_gymSessions, _savedGymSessions) &&
        identical(_workoutPlans, _savedWorkoutPlans);

    const timeout = Duration(seconds: 5);
    await pendingSave.timeout(timeout);
    if (!stillRecovering() || revision == null) return null;
    final head = await _store!.read().timeout(timeout);
    if (!stillRecovering() || head.revision < revision) return null;
    if (head.revision != revision && !canInstall()) return null;

    final input = (
      raw: head.snapshot.workspaceJson,
      id: event.id,
      pending: pending,
    );
    final checked = input.raw.length > 256 * 1024
        ? await compute(_appleLinkInSnapshot, input).timeout(timeout)
        : _appleLinkInSnapshot(input);
    if (checked == null || !stillRecovering()) return null;
    final result = (
      revision: head.revision,
      workspaceJson: checked.workspaceJson,
    );
    if (head.revision == revision) return result;
    if (!canInstall()) return null;

    var installing = false;
    try {
      await _loadRevision(head, canInstall: () => installing = canInstall());
    } finally {
      if (mounted && installing && selection is CalendarEvent) {
        _setWorkspaceState(() {
          _inspected = _data.events
              .where((row) => row.id == selection.id)
              .firstOrNull;
        });
      }
    }
    return mounted && installing ? result : null;
  }

  Future<bool> _retryAppleCopyLink(
    CalendarEvent event,
    _PendingAppleReceipt pending,
  ) async {
    final rebased = await _rebaseAppleReceipt(event, pending);
    if (rebased == null ||
        !mounted ||
        _persistedRevision != rebased.revision ||
        !_hasDurableLocalState ||
        !identical(_unsavedAppleCopies[event.id], pending)) {
      return false;
    }
    if (rebased.workspaceJson case final raw?) {
      await _persistAppleReceipt(event.id, pending, workspaceJson: raw);
    } else {
      _setWorkspaceState(() {
        _unsavedAppleCopies.remove(event.id);
        _appleCopyRevision++;
      });
    }
    return true;
  }

  Future<void> _persistApprovedAppleCopy(
    CalendarEvent event,
    _PendingAppleReceipt pending,
  ) async {
    try {
      await _persistAppleReceipt(event.id, pending);
    } on WorkspaceRevisionConflict {
      if (!await _retryAppleCopyLink(event, pending)) rethrow;
    }
  }

  Future<void> _recoverAppleCopy(CalendarEvent event) async {
    if (_copyingApple || _reviewSaving) return;
    final pending = _unsavedAppleCopies[event.id];
    if (pending == null ||
        !_data.events.any((value) => identical(value, event))) {
      return;
    }
    _copyingApple = true;
    try {
      if (!await _retryAppleCopyLink(event, pending)) {
        if (mounted) _inform('The calendar link could not be saved.');
        return;
      }
      if (mounted) _inform('Calendar link saved.');
    } catch (_) {
      if (mounted) _inform('The calendar link could not be saved.');
    } finally {
      _copyingApple = false;
    }
  }

  Future<void> _updateAppleCopy(CalendarEvent event) async {
    if (_copyingApple || _reviewSaving || !_canUpdateAppleCopy(event)) return;
    final id = _appleCopyFor(event.id)!;
    final revision = _appleCopyVersionFor(event.id)!;
    _copyingApple = true;
    var changedApple = false;
    try {
      final adapter = widget.calendarAdapter;
      if (await adapter.accessStatus() != EventKitCalendarAccess.full) {
        if (mounted) {
          _inform('Connect Apple Calendar in Settings before updating.');
        }
        return;
      }
      if (!mounted) return;
      final scope = await _chooseAppleUpdateScope();
      if (!mounted || scope == null) return;
      final review = await adapter.prepareUpdate(
        target: id,
        expectedRevision: revision,
        draft: EventKitEventDraft(
          title: event.title,
          start: event.start,
          end: event.end,
          allDay: event.allDay,
          location: event.location,
          notes: event.description,
        ),
        updateLocation: scope.location,
        updateNotes: scope.notes,
      );
      if (!mounted) return;
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => _AppleCopyDiff(review: review),
      );
      if (!mounted || approved != true) return;
      if (!await _verifyAppleReviewedSource(
        event,
        () =>
            _canUpdateAppleCopy(event) &&
            _appleCopyFor(event.id) == id &&
            _appleCopyVersionFor(event.id) == revision,
      )) {
        if (mounted) _reportUnverifiedAppleSource();
        return;
      }
      final previousLink = _savedAppleLink(_data.sections, event.id);
      final receipt = await adapter.updateReviewedEvent(
        review,
        confirmed: true,
      );
      changedApple = true;
      if (!mounted) return;
      await _persistApprovedAppleCopy(
        event,
        _PendingAppleReceipt(receipt, previousLink, event),
      );
      if (!mounted) return;
      _inform('Updated in ${review.destination.name}.');
      unawaited(_refreshExternalCalendars(force: true));
    } on PlatformException catch (error) {
      if (!mounted) return;
      _inform(
        changedApple
            ? 'Apple Calendar saved the update. Save its link again in Easy.'
            : switch (error.code) {
                'calendar_copy_changed' =>
                  'The Apple event changed. Review it in Apple Calendar.',
                'calendar_copy_missing' =>
                  'The linked event is unavailable in Apple Calendar.',
                'calendar_no_changes' =>
                  'The selected fields already match Apple Calendar.',
                _ => 'The update could not be confirmed. Check Apple Calendar before trying again.',
              },
      );
    } catch (_) {
      if (mounted) {
        _inform(
          changedApple
              ? 'Apple Calendar saved the update. Save its link again in Easy.'
              : 'The update could not be confirmed. Check Apple Calendar before trying again.',
        );
      }
    } finally {
      _copyingApple = false;
    }
  }

  Future<({bool location, bool notes})?> _chooseAppleUpdateScope() {
    var location = false;
    var notes = false;
    return showDialog<({bool location, bool notes})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, change) => AlertDialog(
          title: const Text('Update Apple copy'),
          scrollable: true,
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Review title and timing'),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include location'),
                  value: location,
                  onChanged: (value) => change(() => location = value),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include notes'),
                  value: notes,
                  onChanged: (value) => change(() => notes = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(context, (location: location, notes: notes)),
              child: const Text('Review update'),
            ),
          ],
        ),
      ),
    );
  }
}

final _appleCopyVersionFormat = RegExp(r'^[a-f0-9]{64}$');

class _AppleCopyDiff extends StatelessWidget {
  const _AppleCopyDiff({required this.review});

  final EventKitUpdateReview review;

  @override
  Widget build(BuildContext context) {
    final format = MaterialLocalizations.of(context);
    String timing(DateTime start, DateTime end, bool allDay) {
      if (allDay) {
        final last = DateTime(end.year, end.month, end.day - 1);
        return sameDay(start, last)
            ? '${format.formatMediumDate(start)} · All day'
            : '${format.formatMediumDate(start)} to ${format.formatMediumDate(last)} · All day';
      }
      String moment(DateTime value) {
        final local = value.toLocal();
        return '${format.formatMediumDate(local)}, ${format.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
      }

      return '${moment(start)} to ${moment(end)}';
    }

    return AlertDialog(
      title: const Text('Update Apple Calendar?'),
      scrollable: true,
      content: SizedBox(
        width: 410,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Text(
              [
                review.destination.name,
                review.destination.accountName,
              ].where((name) => name.isNotEmpty).join(' · '),
            ),
            _copyDetails(
              'Current in Apple Calendar',
              review.before.title,
              timing(
                review.before.start,
                review.before.end,
                review.before.allDay,
              ),
              review.before.location,
              review.before.notes,
            ),
            const Divider(),
            _copyDetails(
              'After update',
              review.draft.title,
              timing(review.start, review.end, review.draft.allDay),
              review.draft.location,
              review.draft.notes,
            ),
            if (review.timeZoneId case final zone?)
              Text(zone, style: contentMetadataStyle),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Update calendar'),
        ),
      ],
    );
  }

  Widget _copyDetails(
    String headline,
    String title,
    String time,
    String? location,
    String? notes,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 5,
    children: [
      Text(headline, style: contentMetadataStyle),
      Text(title, style: sectionHeadingStyle),
      Text(time),
      if (review.updateLocation)
        Text(location == null || location.isEmpty ? 'No location' : location),
      if (review.updateNotes)
        Text(notes == null || notes.isEmpty ? 'No notes' : notes),
    ],
  );
}
