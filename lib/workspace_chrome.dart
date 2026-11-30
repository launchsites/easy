part of 'main.dart';

class _Surface extends StatelessWidget {
  const _Surface({required this.child, this.color = paper, super.key});

  final Widget child;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: line.withAlpha(155)),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand({required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    final color = dark ? const Color(0xffdcead9) : accent;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.wb_twilight_outlined, size: 23, color: color),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            appName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 19,
              letterSpacing: -.7,
              color: dark ? const Color(0xfff5f7f1) : ink,
            ),
          ),
        ),
      ],
    );
  }
}

class _DesktopHeader extends StatelessWidget {
  const _DesktopHeader({required this.onSearch, required this.onCapture});

  final VoidCallback onSearch;
  final VoidCallback onCapture;

  @override
  Widget build(BuildContext context) {
    final chrome = WorkspaceChrome.of(context);
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    final scaler = MediaQuery.textScalerOf(context);
    final labelHeight = scaler.scale(14) * 1.2;
    const buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(9)),
    );
    return SizedBox(
      height: labelHeight > 26 ? labelHeight + 34 : 60,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: NavigationToolbar(
          middleSpacing: 16,
          leading: const Padding(
            padding: EdgeInsetsDirectional.only(start: 10),
            child: SizedBox(width: 120, child: _Brand(dark: true)),
          ),
          middle: SizedBox(
            width: 424,
            child: TextButton(
              onPressed: onSearch,
              style: ButtonStyle(
                shape: const WidgetStatePropertyAll(buttonShape),
                backgroundColor: WidgetStatePropertyAll(chrome.surface),
                foregroundColor: WidgetStatePropertyAll(chrome.mutedForeground),
                overlayColor: WidgetStatePropertyAll(
                  chrome.foreground.withValues(alpha: .07),
                ),
                side: WidgetStateProperty.resolveWith(
                  (states) => BorderSide(
                    color: states.contains(WidgetState.focused)
                        ? chrome.accentForeground
                        : chrome.outline,
                  ),
                ),
                padding: const WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Semantics(
                hint: mac ? 'Command K' : 'Control K',
                child: LayoutBuilder(
                  builder: (context, constraints) => Row(
                    children: [
                      const Icon(Icons.search_rounded, size: 17),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Search workspace',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      if (constraints.maxWidth >= scaler.scale(180)) ...[
                        const SizedBox(width: 10),
                        ExcludeSemantics(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: chrome.background,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: chrome.outline),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Text(
                                mac ? '⌘ K' : 'Ctrl K',
                                style: const TextStyle(fontSize: 10),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          trailing: Tooltip(
            message: mac ? 'New (⌘ N)' : 'New (Ctrl N)',
            excludeFromSemantics: true,
            child: FilledButton.icon(
              onPressed: onCapture,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('New'),
              style: FilledButton.styleFrom(
                backgroundColor: chrome.accentForeground,
                foregroundColor: chrome.background,
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 8,
                ),
                minimumSize: const Size(72, 40),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: buttonShape,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileHeader extends StatelessWidget {
  const _MobileHeader({
    required this.space,
    required this.modes,
    required this.displayBrand,
    required this.onSpaceChanged,
    required this.onSearch,
    required this.onSettings,
  });

  final String? space;
  final List<FocusMode> modes;
  final bool displayBrand;
  final ValueChanged<String?> onSpaceChanged;
  final VoidCallback onSearch;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 8, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: displayBrand
                ? const _Brand(dark: false)
                : const SizedBox.shrink(),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 146),
            child: _ModeControl(
              mode: space,
              modes: modes,
              onModeChanged: onSpaceChanged,
              onSettings: onSettings,
            ),
          ),
          IconButton(
            tooltip: 'Search workspace',
            onPressed: onSearch,
            icon: const Icon(Icons.search_rounded, size: 21),
          ),
        ],
      ),
    );
  }
}

class _ModeControl extends StatelessWidget {
  const _ModeControl({
    required this.mode,
    required this.modes,
    required this.onModeChanged,
    required this.onSettings,
    this.showCurrentMode = true,
  });

  final String? mode;
  final List<FocusMode> modes;
  final ValueChanged<String?> onModeChanged;
  final VoidCallback onSettings;
  final bool showCurrentMode;

  @override
  Widget build(BuildContext context) {
    final current = mode;
    final profile = modes.where((item) => item.id == current).firstOrNull;
    final foreground = profile == null ? muted : Color(profile.color);
    return MenuAnchor(
      builder: (context, controller, _) => TextButton.icon(
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: const Icon(Icons.expand_more_rounded, size: 17),
        iconAlignment: IconAlignment.end,
        label: Text(
          showCurrentMode && profile != null ? profile.name : 'Mode',
          overflow: TextOverflow.ellipsis,
        ),
        style: TextButton.styleFrom(
          foregroundColor: foreground,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          textStyle: Theme.of(context).textTheme.labelLarge
              ?.copyWith(fontSize: 13, fontWeight: FontWeight.w500),
        ),
      ),
      menuChildren: [
        MenuItemButton(
          onPressed: () => onModeChanged(null),
          trailingIcon: current == null
              ? const Icon(Icons.check, size: 18)
              : null,
          child: const Text('No mode'),
        ),
        for (final mode in modes)
          MenuItemButton(
            onPressed: () => onModeChanged(mode.id),
            leadingIcon: Icon(Icons.circle, color: Color(mode.color), size: 8),
            trailingIcon: current == mode.id
                ? const Icon(Icons.check, size: 18)
                : null,
            child: Text(
              mode.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        const Divider(),
        MenuItemButton(
          onPressed: onSettings,
          leadingIcon: const Icon(Icons.settings_outlined, size: 18),
          child: const Text('Settings'),
        ),
      ],
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.destination,
    required this.compact,
    required this.space,
    required this.modes,
    required this.onNavigate,
    required this.onSpaceChanged,
    required this.onSettings,
  });

  final _Destination destination;
  final bool compact;
  final String? space;
  final List<FocusMode> modes;
  final ValueChanged<_Destination> onNavigate;
  final ValueChanged<String?> onSpaceChanged;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final chrome = WorkspaceChrome.of(context);
    return SizedBox(
      width: compact ? 56 : 192,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(1, 2, 1, 6),
              children: [
                for (final item in _Destination.values)
                  _SidebarButton(
                    label: item.label,
                    icon: item.icon,
                    selected: item == destination,
                    compact: compact,
                    onTap: () => onNavigate(item),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(9, 8, 9, 12),
                  child: Divider(color: chrome.outline),
                ),
                if (!compact)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(11, 0, 4, 6),
                    child: Semantics(
                      header: true,
                      child: Text(
                        'Focus modes',
                        style: TextStyle(
                          color: chrome.mutedForeground,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                _SidebarButton(
                  label: 'All spaces',
                  icon: Icons.grid_view_rounded,
                  selected: space == null,
                  compact: compact,
                  onTap: () => onSpaceChanged(null),
                ),
                for (final mode in modes)
                  _SidebarButton(
                    label: mode.name,
                    icon: switch (mode.id) {
                      'work' => Icons.work_outline_rounded,
                      'personal' => Icons.person_outline_rounded,
                      'study' => Icons.school_outlined,
                      'gym' => Icons.fitness_center_rounded,
                      'health' => Icons.favorite_border_rounded,
                      _ => null,
                    },
                    tint: Color(mode.color),
                    selected: space == mode.id,
                    compact: compact,
                    onTap: () => onSpaceChanged(mode.id),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 5, 10, 7),
            child: Divider(color: chrome.outline),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: _SidebarButton(
              label: 'Settings',
              icon: Icons.settings_outlined,
              selected: false,
              compact: compact,
              onTap: onSettings,
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarButton extends StatelessWidget {
  const _SidebarButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.compact,
    required this.onTap,
    this.tint,
  });

  final String label;
  final IconData? icon;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final chrome = WorkspaceChrome.of(context);
    final foreground = selected ? chrome.onSelection : chrome.mutedForeground;
    final glyphColor = tint == null
        ? (selected ? chrome.accentForeground : foreground)
        : readableTint(
            tint!,
            surface: selected ? chrome.selection : chrome.background,
            foreground: foreground,
          );
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: TextButton(
          onPressed: onTap,
          style: ButtonStyle(
            shape: const WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(9)),
              ),
            ),
            backgroundColor: WidgetStatePropertyAll(
              selected ? chrome.selection : Colors.transparent,
            ),
            overlayColor: WidgetStatePropertyAll(
              chrome.foreground.withValues(alpha: .07),
            ),
            foregroundColor: WidgetStatePropertyAll(foreground),
            side: WidgetStateProperty.resolveWith(
              (states) => BorderSide(
                color: states.contains(WidgetState.focused)
                    ? chrome.accentForeground
                    : selected
                    ? chrome.outline
                    : Colors.transparent,
              ),
            ),
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
            minimumSize: const WidgetStatePropertyAll(Size(0, 41)),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Semantics(
            label: label,
            selected: selected,
            excludeSemantics: true,
            child: Stack(
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 0 : 10,
                    vertical: 9,
                  ),
                  child: Row(
                    mainAxisAlignment: compact
                        ? MainAxisAlignment.center
                        : MainAxisAlignment.start,
                    children: [
                      SizedBox.square(
                        dimension: 22,
                        child: icon != null
                            ? Icon(icon, size: 17, color: glyphColor)
                            : Center(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    label
                                        .trim()
                                        .toUpperCase()
                                        .characters
                                        .take(2)
                                        .string,
                                    maxLines: 1,
                                    style: TextStyle(
                                      color: glyphColor,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      if (!compact) ...[
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (selected)
                  PositionedDirectional(
                    start: 0,
                    top: 12,
                    bottom: 12,
                    child: SizedBox(
                      width: 2,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: glyphColor,
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _recordId(Object record) => switch (record) {
  CalendarEvent() => record.id,
  TaskItem() => record.id,
  NoteItem() => record.id,
  _ => throw ArgumentError.value(record),
};

String _recordTitle(Object record) => switch (record) {
  CalendarEvent() => record.title,
  TaskItem() => record.title,
  NoteItem() => record.title,
  _ => throw ArgumentError.value(record),
};

RecordKind _recordKind(Object record) => switch (record) {
  CalendarEvent() => RecordKind.event,
  TaskItem() => RecordKind.task,
  NoteItem() => RecordKind.note,
  _ => throw ArgumentError.value(record),
};

class _RecordDetails extends StatelessWidget {
  const _RecordDetails({
    required this.record,
    required this.onEdit,
    required this.onDelete,
    this.onClose,
    this.onToggleDone,
    this.noteTargets = const [],
    this.onOpenNoteLink,
    this.onEstimate,
    this.onAppleCopy,
    this.appleActionLabel,
    this.onRepeat,
    this.repeatingTask = false,
    this.onAssignPlace,
    this.onAddSubtask,
    this.onBreakdown,
    this.onReminder,
    this.reminderSet = false,
    this.onSchedule,
    this.onTimingHistory,
    this.onTrackActivity,
    this.onRemoveFutureBlocks,
    this.centered = false,
  });

  final Object record;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onClose;
  final VoidCallback? onToggleDone;
  final List<NoteTarget> noteTargets;
  final ValueChanged<NoteLink>? onOpenNoteLink;
  final VoidCallback? onEstimate;
  final VoidCallback? onAppleCopy;
  final String? appleActionLabel;
  final VoidCallback? onRepeat;
  final bool repeatingTask;
  final VoidCallback? onAssignPlace;
  final VoidCallback? onAddSubtask;
  final VoidCallback? onBreakdown;
  final VoidCallback? onReminder;
  final bool reminderSet;
  final VoidCallback? onSchedule;
  final VoidCallback? onTimingHistory;
  final VoidCallback? onTrackActivity;
  final VoidCallback? onRemoveFutureBlocks;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final item = record;
    final localizations = MaterialLocalizations.of(context);
    String day(DateTime date) => localizations.formatFullDate(date);
    String time(DateTime date) => localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final taskDeadline = item is TaskItem ? item.dueAt?.toLocal() : null;
    final taskSurface = centered && item is TaskItem;
    final canEdit =
        (item is! CalendarEvent || !item.isReadOnly) &&
        (item is! TaskItem || !repeatingTask || !item.done);
    final rows = switch (item) {
      CalendarEvent() => [
        (Icons.calendar_today_outlined, day(item.start)),
        if (item.allDay)
          (Icons.schedule_outlined, 'All day')
        else
          (
            Icons.schedule_outlined,
            sameDay(item.start, item.end)
                ? '${time(item.start)} – ${time(item.end)}'
                : '${time(item.start)} – ${day(item.end)}, ${time(item.end)}',
          ),
        if (item.location?.isNotEmpty ?? false)
          (Icons.place_outlined, item.location!),
        (
          Icons.circle_outlined,
          item.sourceLabel ??
              WorkspaceCategoryPalette.labelFor(context, item.category),
        ),
      ],
      TaskItem() => [
        (Icons.check_box_outlined, item.done ? 'Completed' : 'Open'),
        if (item.schedulingHold case final hold? when !item.done)
          (Icons.schedule_outlined, hold.message),
        if (repeatingTask) (Icons.repeat_rounded, 'Repeating task'),
        if (taskDeadline != null)
          (
            Icons.calendar_today_outlined,
            'Due ${day(taskDeadline)}, ${time(taskDeadline)}',
          )
        else if (item.date != null)
          (Icons.calendar_today_outlined, day(item.date!)),
        (
          Icons.circle_outlined,
          WorkspaceCategoryPalette.labelFor(context, item.category),
        ),
        if (item.estimatedMinutes case final minutes?)
          (Icons.timer_outlined, '$minutes min estimate'),
      ],
      NoteItem() => [
        (
          Icons.schedule_outlined,
          'Edited ${localizations.formatMediumDate(item.updated)}',
        ),
      ],
      _ => <(IconData, String)>[],
    };
    final edit = canEdit
        ? FilledButton.tonal(
            onPressed: onEdit,
            child: Text(
              item is CalendarEvent && item.plannedTaskId != null
                  ? 'Move block'
                  : 'Edit',
            ),
          )
        : null;
    final completion = item is TaskItem && onToggleDone != null
        ? TextButton(
            onPressed: onToggleDone,
            child: Text(item.done ? 'Reopen' : 'Mark done'),
          )
        : null;
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: centered ? 840 : double.infinity),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            centered ? 36 : 25,
            onClose == null ? 11 : 22,
            centered ? 36 : 25,
            27,
          ),
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (centered && onClose != null) ...[
                  IconButton(
                    tooltip: 'Close details',
                    onPressed: onClose,
                    style: IconButton.styleFrom(
                      backgroundColor: raisedPaper,
                      foregroundColor: accent,
                      side: const BorderSide(color: line),
                    ),
                    icon: const BackButtonIcon(),
                  ),
                  const SizedBox(height: 16),
                ],
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          _recordTitle(record),
                          style: TextStyle(
                            fontSize: centered ? 36 : 24,
                            fontWeight: FontWeight.w700,
                            letterSpacing: centered ? -1.6 : -.8,
                            height: 1.15,
                          ),
                        ),
                      ),
                    ),
                    if (onClose != null && !centered)
                      IconButton(
                        tooltip: 'Close details',
                        onPressed: onClose,
                        icon: const Icon(Icons.close_rounded, size: 19),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                if (taskSurface)
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final (icon, label) in rows)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: icon == Icons.check_box_outlined
                                ? softAccent
                                : raisedPaper,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: line),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 6,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(icon, color: accent, size: 15),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    label,
                                    style: contentMetadataStyle,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  )
                else
                  for (final (icon, label) in rows)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          Icon(icon, color: muted, size: 17),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(label, style: contentMetadataStyle),
                          ),
                        ],
                      ),
                    ),
                if (item is NoteItem &&
                    (item.body.trim().isNotEmpty || item.links.isNotEmpty)) ...[
                  const Divider(),
                  const SizedBox(height: 14),
                  NotePreview(
                    note: item,
                    targets: noteTargets,
                    onOpenLink: onOpenNoteLink,
                  ),
                ],
                if (item case CalendarEvent(
                  description: final description?,
                )) ...[
                  const Divider(),
                  const SizedBox(height: 14),
                  SelectableText(
                    description,
                    style: const TextStyle(height: 1.6, fontSize: 14),
                  ),
                ],
                if (item is! CalendarEvent ||
                    !item.isReadOnly ||
                    onTrackActivity != null) ...[
                  SizedBox(height: taskSurface ? 20 : 14),
                  if (taskSurface && (edit != null || completion != null)) ...[
                    Wrap(
                      spacing: 7,
                      runSpacing: 4,
                      children: [?edit, ?completion],
                    ),
                    const SizedBox(height: 14),
                    const Divider(),
                    const SizedBox(height: 4),
                  ],
                  Wrap(
                    spacing: taskSurface ? 3 : 8,
                    children: [
                      if (!taskSurface) ...[?edit, ?completion],
                      if (onTrackActivity != null)
                        TextButton(
                          onPressed: onTrackActivity,
                          child: const Text('Track time'),
                        ),
                      if (onEstimate != null)
                        TextButton(
                          onPressed: onEstimate,
                          child: const Text('Suggest duration'),
                        ),
                      if (onAppleCopy != null)
                        TextButton(
                          onPressed: onAppleCopy,
                          child: Text(
                            appleActionLabel ?? 'Copy to Apple Calendar',
                          ),
                        ),
                      if (onRepeat != null)
                        TextButton(
                          onPressed: onRepeat,
                          child: Text(
                            repeatingTask ||
                                    item is CalendarEvent &&
                                        item.recurringSeriesId != null
                                ? 'Repeat rule'
                                : 'Repeat',
                          ),
                        ),
                      if (onAssignPlace != null)
                        TextButton(
                          onPressed: onAssignPlace,
                          child: const Text('Travel place'),
                        ),
                      if (onAddSubtask != null)
                        TextButton(
                          onPressed: onAddSubtask,
                          child: const Text('Add subtask'),
                        ),
                      if (onBreakdown != null)
                        TextButton(
                          onPressed: onBreakdown,
                          child: const Text('Break down'),
                        ),
                      if (onReminder != null)
                        TextButton(
                          onPressed: onReminder,
                          child: Text(
                            reminderSet ? 'Edit reminder' : 'Set reminder',
                          ),
                        ),
                      if (onSchedule != null)
                        TextButton(
                          onPressed: onSchedule,
                          child: const Text('Schedule'),
                        ),
                      if (onTimingHistory != null)
                        TextButton(
                          onPressed: onTimingHistory,
                          child: const Text('Timing history'),
                        ),
                      if (onRemoveFutureBlocks != null)
                        TextButton(
                          onPressed: onRemoveFutureBlocks,
                          child: const Text('Review future blocks'),
                        ),
                      if (canEdit)
                        TextButton(
                          onPressed: onDelete,
                          style: TextButton.styleFrom(foregroundColor: muted),
                          child: Text(
                            repeatingTask ||
                                    item is CalendarEvent &&
                                        item.recurringSeriesId != null
                                ? 'Skip'
                                : 'Delete',
                          ),
                        ),
                    ],
                  ),
                ],
                if (item case TaskItem(notes: final notes?)
                    when notes.trim().isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Divider(),
                  const SizedBox(height: 14),
                  SelectableText(
                    notes,
                    style: const TextStyle(height: 1.6, fontSize: 14),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
