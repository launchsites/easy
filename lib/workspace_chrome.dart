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
    final chrome = WorkspaceChrome.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: dark ? chrome.accentForeground : softAccent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: _chromeIcon(
            _ChromeGlyph.mark,
            dark ? chrome.background : accent,
            size: 17,
          ),
        ),
        const SizedBox(width: 9),
        Flexible(
          child: Text(
            appName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 18,
              letterSpacing: -.6,
              color: dark ? chrome.foreground : ink,
            ),
          ),
        ),
      ],
    );
  }
}

enum _ChromeGlyph { mark, search, today, calendar, tasks, notes }

Widget _chromeIcon(_ChromeGlyph glyph, Color color, {double size = 18}) =>
    CustomPaint(
      size: Size.square(size),
      painter: _ChromeIconPainter(glyph, color),
    );

class _ChromeIconPainter extends CustomPainter {
  const _ChromeIconPainter(this.glyph, this.color);

  final _ChromeGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 20, size.height / 20);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.5;
    void line(double x1, double y1, double x2, double y2) =>
        canvas.drawLine(Offset(x1, y1), Offset(x2, y2), stroke);
    void outline(double left, double top, double right, double bottom) =>
        canvas.drawRRect(
          RRect.fromLTRBR(left, top, right, bottom, const Radius.circular(2)),
          stroke,
        );

    switch (glyph) {
      case _ChromeGlyph.mark:
        stroke.strokeWidth = 2.2;
        canvas.drawPath(
          Path()
            ..moveTo(15.5, 4)
            ..lineTo(5.5, 4)
            ..lineTo(5.5, 16)
            ..lineTo(15.5, 16),
          stroke,
        );
        line(5.5, 10, 12.8, 10);
      case _ChromeGlyph.search:
        canvas.drawCircle(const Offset(8.6, 8.6), 4.8, stroke);
        line(12.2, 12.2, 16.6, 16.6);
      case _ChromeGlyph.today:
        canvas.drawCircle(const Offset(10, 10), 3.4, stroke);
        for (final (x1, y1, x2, y2) in const [
          (10.0, 2.2, 10.0, 4.0),
          (10.0, 16.0, 10.0, 17.8),
          (2.2, 10.0, 4.0, 10.0),
          (16.0, 10.0, 17.8, 10.0),
          (4.5, 4.5, 5.8, 5.8),
          (14.2, 14.2, 15.5, 15.5),
          (4.5, 15.5, 5.8, 14.2),
          (14.2, 5.8, 15.5, 4.5),
        ]) {
          line(x1, y1, x2, y2);
        }
      case _ChromeGlyph.calendar:
        outline(3.2, 4.8, 16.8, 16.8);
        line(3.2, 8.6, 16.8, 8.6);
        line(7, 3, 7, 6.2);
        line(13, 3, 13, 6.2);
      case _ChromeGlyph.tasks:
        outline(3.7, 3.7, 16.3, 16.3);
        canvas.drawPath(
          Path()
            ..moveTo(6.7, 10.1)
            ..lineTo(9.1, 12.3)
            ..lineTo(13.3, 7.7),
          stroke,
        );
      case _ChromeGlyph.notes:
        outline(4.3, 3.4, 15.7, 16.6);
        line(7.2, 7.3, 12.8, 7.3);
        line(7.2, 10.2, 12.8, 10.2);
        line(7.2, 13.1, 11.3, 13.1);
    }
  }

  @override
  bool shouldRepaint(_ChromeIconPainter oldDelegate) =>
      glyph != oldDelegate.glyph || color != oldDelegate.color;
}

class _DesktopHeader extends StatelessWidget {
  const _DesktopHeader({
    required this.onSearch,
    required this.onNew,
    required this.onOpenDrafts,
    required this.onChat,
    required this.chatOpen,
    required this.onRecord,
    required this.onMealPhoto,
    required this.mealPhotoUsesAi,
    required this.onMealLog,
  });

  final VoidCallback onSearch;
  final VoidCallback onNew;
  final VoidCallback onOpenDrafts;
  final VoidCallback? onChat;
  final bool chatOpen;
  final VoidCallback? onRecord;
  final VoidCallback? onMealPhoto;
  final bool mealPhotoUsesAi;
  final VoidCallback? onMealLog;

  @override
  Widget build(BuildContext context) {
    final chrome = WorkspaceChrome.of(context);
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    final scaler = MediaQuery.textScalerOf(context);
    final labelHeight = scaler.scale(14) * 1.2;
    const buttonShape = StadiumBorder();
    final searchFill = Color.lerp(chrome.background, chrome.surface, .74)!;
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
            width: 392,
            child: TextButton(
              onPressed: onSearch,
              style: ButtonStyle(
                shape: const WidgetStatePropertyAll(buttonShape),
                backgroundColor: WidgetStatePropertyAll(searchFill),
                foregroundColor: WidgetStatePropertyAll(chrome.mutedForeground),
                overlayColor: WidgetStatePropertyAll(
                  chrome.foreground.withValues(alpha: .07),
                ),
                side: WidgetStateProperty.resolveWith(
                  (states) => BorderSide(
                    color: states.contains(WidgetState.focused)
                        ? chrome.accentForeground
                        : chrome.outline.withValues(alpha: .72),
                  ),
                ),
                padding: const WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                ),
                minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Semantics(
                hint: mac ? 'Command K' : 'Control K',
                child: LayoutBuilder(
                  builder: (context, constraints) => Row(
                    children: [
                      _chromeIcon(_ChromeGlyph.search, chrome.mutedForeground),
                      const SizedBox(width: 9),
                      const Expanded(
                        child: Text(
                          'Search workspace',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            letterSpacing: -.10,
                          ),
                        ),
                      ),
                      if (constraints.maxWidth >= scaler.scale(180)) ...[
                        const SizedBox(width: 10),
                        ExcludeSemantics(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: chrome.foreground.withValues(alpha: .075),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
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
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              if (onChat case final chat?)
                Semantics(
                  container: true,
                  expanded: chatOpen,
                  child: TextButton.icon(
                    onPressed: chat,
                    icon: const Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 16,
                    ),
                    label: Text('Ask $appName'),
                    style: TextButton.styleFrom(
                      foregroundColor: chatOpen
                          ? chrome.accentForeground
                          : chrome.foreground,
                      backgroundColor: chatOpen ? chrome.surface : null,
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      shape: buttonShape,
                    ),
                  ),
                ),
              MenuAnchor(
                builder: (context, controller, child) => TextButton.icon(
                  onPressed: () => controller.isOpen
                      ? controller.close()
                      : controller.open(),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 19),
                  iconAlignment: IconAlignment.end,
                  label: const Text('More'),
                  style: TextButton.styleFrom(
                    foregroundColor: chrome.foreground,
                    shape: buttonShape,
                  ),
                ),
                menuChildren: [
                  if (onRecord case final record?)
                    MenuItemButton(
                      leadingIcon: const Icon(Icons.mic_none_rounded),
                      onPressed: record,
                      child: const Text('Record voice note'),
                    ),
                  if (onMealPhoto case final photo?)
                    MenuItemButton(
                      leadingIcon: const Icon(Icons.add_a_photo_outlined),
                      onPressed: photo,
                      child: Text(
                        mealPhotoUsesAi ? 'Meal photo with AI' : 'Meal photo',
                      ),
                    ),
                  if (onMealLog case final log?)
                    MenuItemButton(
                      leadingIcon: const Icon(Icons.restaurant_outlined),
                      onPressed: log,
                      child: const Text('Meal log'),
                    ),
                  MenuItemButton(
                    leadingIcon: const Icon(Icons.inbox_outlined),
                    onPressed: onOpenDrafts,
                    child: const Text('Saved drafts'),
                  ),
                ],
              ),
              FilledButton.icon(
                onPressed: onNew,
                icon: const Icon(Icons.add_rounded, size: 17),
                label: Semantics(
                  hint: mac ? 'Command N' : 'Control N',
                  child: const Text('New'),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: chrome.accentForeground,
                  foregroundColor: chrome.background,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  minimumSize: const Size(72, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: buttonShape,
                ),
              ),
            ],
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
                    glyph: switch (item) {
                      _Destination.today => _ChromeGlyph.today,
                      _Destination.calendar => _ChromeGlyph.calendar,
                      _Destination.tasks => _ChromeGlyph.tasks,
                      _Destination.notes => _ChromeGlyph.notes,
                    },
                    selected: item == destination,
                    compact: compact,
                    onTap: () => onNavigate(item),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(9, 8, 9, 12),
                  child: Divider(color: chrome.outline.withValues(alpha: .65)),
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
                          letterSpacing: .2,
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
            child: Divider(color: chrome.outline.withValues(alpha: .65)),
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
    required this.selected,
    required this.compact,
    required this.onTap,
    this.icon,
    this.glyph,
    this.tint,
  });

  final String label;
  final IconData? icon;
  final _ChromeGlyph? glyph;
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
    final button = TextButton(
      onPressed: onTap,
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(11)),
          ),
        ),
        backgroundColor: WidgetStatePropertyAll(
          selected ? chrome.selection : Colors.transparent,
        ),
        overlayColor: WidgetStateProperty.resolveWith(
          (states) => chrome.foreground.withValues(
            alpha: states.contains(WidgetState.pressed) ? .10 : .055,
          ),
        ),
        foregroundColor: WidgetStatePropertyAll(foreground),
        side: WidgetStateProperty.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.focused)
                ? chrome.accentForeground.withValues(alpha: .8)
                : Colors.transparent,
          ),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        minimumSize: WidgetStatePropertyAll(Size(0, compact ? 44 : 48)),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Semantics(
        label: label,
        selected: selected,
        excludeSemantics: true,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 0 : 12,
            vertical: 8,
          ),
          child: Row(
            mainAxisAlignment: compact
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: [
              SizedBox.square(
                dimension: 24,
                child: Center(
                  child: switch ((glyph, icon)) {
                    (final glyph?, _) => _chromeIcon(
                      glyph,
                      glyphColor,
                      size: 20,
                    ),
                    (_, final icon?) => Icon(icon, size: 19, color: glyphColor),
                    _ => FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label.trim().toUpperCase().characters.take(2).string,
                        maxLines: 1,
                        style: TextStyle(
                          color: glyphColor,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  },
                ),
              ),
              if (!compact) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      letterSpacing: -.1,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: compact
          ? Tooltip(message: label, excludeFromSemantics: true, child: button)
          : button,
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
    this.onCreateFromSelection,
    this.onDuplicateNote,
    this.onArchiveNote,
    this.onExportNote,
    this.onOpenNotePhotos,
    this.linkedNotes = const [],
    this.onOpenLinkedNote,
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
  final ValueChanged<NoteSelectionDraft>? onCreateFromSelection;
  final VoidCallback? onDuplicateNote;
  final VoidCallback? onArchiveNote;
  final VoidCallback? onExportNote;
  final VoidCallback? onOpenNotePhotos;
  final List<NoteItem> linkedNotes;
  final ValueChanged<NoteItem>? onOpenLinkedNote;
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
        if (item.archived) (Icons.archive_outlined, 'Archived'),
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
                    onCreateFromSelection: onCreateFromSelection,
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
                      if (onDuplicateNote != null && item is NoteItem)
                        TextButton(
                          onPressed: onDuplicateNote,
                          child: const Text('Duplicate note'),
                        ),
                      if (onArchiveNote != null && item is NoteItem)
                        TextButton(
                          onPressed: onArchiveNote,
                          child: Text(
                            item.archived ? 'Unarchive note' : 'Archive note',
                          ),
                        ),
                      if (onExportNote != null && item is NoteItem)
                        TextButton(
                          onPressed: onExportNote,
                          child: const Text('Export Markdown'),
                        ),
                      if (onOpenNotePhotos != null && item is NoteItem)
                        TextButton.icon(
                          onPressed: onOpenNotePhotos,
                          icon: const Icon(Icons.image_outlined),
                          label: const Text('Photos'),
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
                                : item is NoteItem
                                ? 'Move to Recently Deleted'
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
                if (linkedNotes.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Divider(),
                  const SizedBox(height: 14),
                  Semantics(
                    header: true,
                    child: const Text(
                      'Linked notes',
                      style: sectionHeadingStyle,
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: ListView.builder(
                      primary: false,
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      itemCount: linkedNotes.length,
                      itemBuilder: (context, index) {
                        final note = linkedNotes[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                            Icons.notes_rounded,
                            size: 19,
                            color: accent,
                          ),
                          title: Text(
                            _recordTitle(note),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => onOpenLinkedNote?.call(note),
                        );
                      },
                    ),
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
