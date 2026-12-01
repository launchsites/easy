import 'package:material_ui/material_ui.dart';

import 'note_drafts.dart';
import 'note_model.dart';
import 'note_trash.dart';

enum NoteRecoveryResult { recovered, changed, conflict, failed }

final class NoteRecoverySnapshot {
  const NoteRecoverySnapshot({
    required this.drafts,
    required this.deleted,
    required this.restorableDraftIds,
    required this.restorableDeletedIds,
    required this.damagedDrafts,
    required this.draftReadFailed,
    this.archived = const [],
  });

  final List<NoteDraft> drafts;
  final List<NoteTrashEntry> deleted;
  final List<NoteItem> archived;
  final Set<String> restorableDraftIds;
  final Set<String> restorableDeletedIds;
  final int damagedDrafts;
  final bool draftReadFailed;
}

class NoteRecoveryDialog extends StatefulWidget {
  const NoteRecoveryDialog({
    required this.read,
    required this.recoverDraft,
    required this.discardDraft,
    required this.restoreDeleted,
    this.restoreArchived,
    super.key,
  });

  final Future<NoteRecoverySnapshot> Function() read;
  final Future<NoteRecoveryResult> Function(NoteDraft, {required bool asCopy})
  recoverDraft;
  final Future<NoteRecoveryResult> Function(NoteDraft) discardDraft;
  final Future<bool> Function(NoteTrashEntry, {required bool asCopy})
  restoreDeleted;
  final Future<bool> Function(NoteItem)? restoreArchived;

  @override
  State<NoteRecoveryDialog> createState() => _NoteRecoveryDialogState();
}

class _NoteRecoveryDialogState extends State<NoteRecoveryDialog> {
  late Future<NoteRecoverySnapshot> _read = widget.read();
  final _archiveSearch = TextEditingController();
  final _copyOnly = <String>{};
  bool _working = false;
  String? _message;

  @override
  void dispose() {
    _archiveSearch.dispose();
    super.dispose();
  }

  void _refresh() => setState(() => _read = widget.read());

  Future<void> _run(
    Future<NoteRecoveryResult> Function() action, {
    required String success,
    required String failure,
    String? draftId,
  }) async {
    if (_working) return;
    setState(() {
      _working = true;
      _message = null;
    });
    NoteRecoveryResult result;
    try {
      result = await action();
    } catch (_) {
      result = NoteRecoveryResult.failed;
    }
    if (!mounted) return;
    setState(() {
      _working = false;
      if (result == NoteRecoveryResult.recovered ||
          result == NoteRecoveryResult.changed) {
        _read = widget.read();
      }
      if (result == NoteRecoveryResult.conflict && draftId != null) {
        _copyOnly.add(draftId);
      }
      _message = switch (result) {
        NoteRecoveryResult.recovered => success,
        NoteRecoveryResult.changed =>
          'This item changed. Review the current version.',
        NoteRecoveryResult.conflict =>
          'The saved note changed. You can save the draft as a copy.',
        NoteRecoveryResult.failed => failure,
      };
    });
  }

  Future<void> _discard(NoteDraft draft) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard draft?'),
        content: const Text('The saved note will keep its current content.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard draft'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
      () => widget.discardDraft(draft),
      success: 'Draft discarded.',
      failure: 'The draft could not be discarded.',
      draftId: draft.id,
    );
  }

  Future<void> _preview(NoteItem note) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(_title(note), maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 480,
        child: note.body.isEmpty
            ? const Text('This note has no body.')
            : SelectableText(note.body),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final media = MediaQuery.of(context);
    final tabHeight = media.textScaler.scale(46).clamp(46.0, 84.0);
    final showArchive = widget.restoreArchived != null;
    final scrollTabs = showArchive && media.textScaler.scale(16) > 22;
    final reducedMotion = media.disableAnimations || media.reduceMotion;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      insetAnimationDuration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 100),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 580,
        height: 490,
        child: DefaultTabController(
          length: showArchive ? 3 : 2,
          animationDuration: reducedMotion ? Duration.zero : null,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final room = constraints.maxHeight;
              const paneSpace = 88.0;
              final tabSpace = tabHeight + 4;
              final showTabs = room >= tabSpace + paneSpace;
              final chromeSpace =
                  (room - paneSpace - (showTabs ? tabSpace : 0) - 2).clamp(
                    0.0,
                    room,
                  );
              final preferredHeaderSpace = media.textScaler.scale(58);
              final messageSpace = _message != null && chromeSpace >= 54
                  ? (chromeSpace - preferredHeaderSpace).clamp(
                      54.0,
                      chromeSpace,
                    )
                  : 0.0;
              final headerSpace = chromeSpace - messageSpace;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (headerSpace >= 58)
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: headerSpace),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          17,
                          9,
                          6,
                          0,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Semantics(
                                header: true,
                                child: Text(
                                  'Note recovery',
                                  style: theme.textTheme.titleLarge,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Close note recovery',
                              onPressed: () => Navigator.maybePop(context),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (showTabs)
                    TabBar(
                      isScrollable: scrollTabs,
                      tabAlignment: scrollTabs ? TabAlignment.start : null,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 10),
                      tabs: [
                        for (final label in [
                          'Drafts',
                          if (showArchive) 'Archive',
                          'Recently Deleted',
                        ])
                          Tab(
                            height: tabHeight,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: (constraints.maxWidth - 20).clamp(
                                  0.0,
                                  double.infinity,
                                ),
                              ),
                              child: Text(
                                label,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                      ],
                    ),
                  if (_working) const LinearProgressIndicator(minHeight: 2),
                  if (_message case final message? when messageSpace > 0)
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: messageSpace),
                      child: Semantics(
                        liveRegion: true,
                        child: SingleChildScrollView(
                          primary: false,
                          padding: const EdgeInsets.fromLTRB(16, 9, 16, 2),
                          child: Text(
                            message,
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: FutureBuilder<NoteRecoverySnapshot>(
                      future: _read,
                      builder: (context, state) {
                        if (state.hasError) {
                          return _status(
                            'Note recovery could not be opened.',
                            retry: true,
                          );
                        }
                        final snapshot = state.data;
                        if (snapshot == null) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        return TabBarView(
                          children: [
                            _drafts(snapshot),
                            if (showArchive) _archive(snapshot),
                            _deleted(snapshot),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _drafts(NoteRecoverySnapshot snapshot) {
    final drafts = snapshot.drafts;
    final problem = snapshot.draftReadFailed
        ? 'The device’s draft storage could not be read.'
        : snapshot.damagedDrafts > 0
        ? 'Some drafts could not be read.'
        : null;
    if (drafts.isEmpty && problem == null) {
      return _status('No drafts to recover.');
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 14),
      itemCount: drafts.length + (problem == null ? 0 : 1),
      separatorBuilder: (_, _) => const Divider(),
      itemBuilder: (_, index) {
        if (problem != null && index == 0) {
          return _status(problem, retry: snapshot.draftReadFailed);
        }
        final draft = drafts[index - (problem == null ? 0 : 1)];
        final asCopy =
            _copyOnly.contains(draft.id) ||
            !snapshot.restorableDraftIds.contains(draft.id);
        return _row(
          draft.note,
          timestamp: draft.editedAt,
          action: asCopy ? 'Save as copy' : 'Recover',
          onAction: () => _run(
            () => widget.recoverDraft(draft, asCopy: asCopy),
            success: asCopy ? 'Draft saved as a copy.' : 'Draft recovered.',
            failure: 'The draft could not be recovered. It is still available.',
            draftId: draft.id,
          ),
          onDiscard: () => _discard(draft),
        );
      },
    );
  }

  Widget _deleted(NoteRecoverySnapshot snapshot) {
    final deleted = snapshot.deleted;
    if (deleted.isEmpty) return _status('No recently deleted notes.');
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 14),
      itemCount: deleted.length,
      separatorBuilder: (_, _) => const Divider(),
      itemBuilder: (_, index) {
        final item = deleted[index];
        final asCopy = !snapshot.restorableDeletedIds.contains(item.id);
        return _row(
          item.note,
          timestamp: item.deletedAt,
          action: asCopy ? 'Restore as copy' : 'Restore',
          onAction: () => _run(
            () async => await widget.restoreDeleted(item, asCopy: asCopy)
                ? NoteRecoveryResult.recovered
                : NoteRecoveryResult.failed,
            success: asCopy ? 'Note restored as a copy.' : 'Note restored.',
            failure: 'The note could not be restored.',
          ),
        );
      },
    );
  }

  Widget _archive(NoteRecoverySnapshot snapshot) {
    final archived = snapshot.archived;
    if (archived.isEmpty) return _status('No archived notes.');
    final query = _archiveSearch.text.trim().toLowerCase();
    final matches = query.isEmpty
        ? archived
        : archived
              .where(
                (note) => [
                  note.title,
                  note.body,
                  ?note.folder,
                  ...note.tags,
                ].any((text) => text.toLowerCase().contains(query)),
              )
              .toList();
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 12, 15, 0),
            child: TextField(
              controller: _archiveSearch,
              autofillHints: null,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                labelText: 'Search archive',
                prefixIcon: Icon(Icons.search_rounded, size: 20),
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
          ),
        ),
        if (matches.isEmpty)
          SliverToBoxAdapter(child: _status('No matching archived notes.')),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 14),
          sliver: SliverList.separated(
            itemCount: matches.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (_, index) {
              final note = matches[index];
              return _row(
                note,
                timestamp: note.archivedAt!,
                action: 'Unarchive',
                onAction: () => _run(
                  () async => await widget.restoreArchived!(note)
                      ? NoteRecoveryResult.recovered
                      : NoteRecoveryResult.failed,
                  success: 'Note unarchived.',
                  failure: 'The note could not be unarchived.',
                ),
                onOpen: () => Navigator.pop(context, note),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _row(
    NoteItem note, {
    required DateTime timestamp,
    required String action,
    required VoidCallback onAction,
    VoidCallback? onDiscard,
    VoidCallback? onOpen,
  }) {
    final colors = Theme.of(context).colorScheme;
    final labels = MaterialLocalizations.of(context);
    final date = timestamp.toLocal();
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(5, 9, 5, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            _title(note),
            style: Theme.of(context).textTheme.titleSmall,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            '${labels.formatMediumDate(date)} · ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          Wrap(
            spacing: 4,
            children: [
              TextButton(
                onPressed: _working ? null : onAction,
                child: Text(action),
              ),
              TextButton(
                onPressed: _working ? null : onOpen ?? () => _preview(note),
                child: Text(onOpen == null ? 'Preview' : 'Open note'),
              ),
              if (onDiscard != null)
                TextButton(
                  onPressed: _working ? null : onDiscard,
                  child: const Text('Discard'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _status(String text, {bool retry = false}) => Padding(
    padding: const EdgeInsets.all(16),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        Text(
          text,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        if (retry) TextButton(onPressed: _refresh, child: const Text('Retry')),
      ],
    ),
  );
}

String _title(NoteItem note) =>
    note.title.trim().isEmpty ? 'Untitled' : note.title;
