import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../ui_theme.dart';
import 'focus_mode.dart';

typedef SaveFocusMode = Future<FocusModeSaveResult> Function(
  FocusMode? original,
  FocusMode? replacement,
);

class FocusModeSaveResult {
  const FocusModeSaveResult.saved(List<FocusMode> this.modes) : problem = null;

  const FocusModeSaveResult.failed(String this.problem, {this.modes});

  final List<FocusMode>? modes;
  final String? problem;
}

class FocusModesPage extends StatefulWidget {
  const FocusModesPage({
    required this.modes,
    required this.categories,
    required this.onSave,
    super.key,
  });

  final List<FocusMode> modes;
  final Map<String, String> categories;
  final SaveFocusMode onSave;

  @override
  State<FocusModesPage> createState() => _FocusModesPageState();
}

class _FocusModesPageState extends State<FocusModesPage> {
  late List<FocusMode> _modes = List.unmodifiable(widget.modes);

  @override
  void didUpdateWidget(covariant FocusModesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.modes != oldWidget.modes) {
      _modes = List.unmodifiable(widget.modes);
    }
  }

  Future<void> _edit([FocusMode? mode]) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => _ModeEditor(
          mode: mode,
          categories: Map.unmodifiable(widget.categories),
          save: (replacement) async {
            final result = await widget.onSave(mode, replacement);
            if (result.modes case final modes? when mounted) {
              setState(() => _modes = List.unmodifiable(modes));
            }
            return result.problem;
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final metadata = contentMetadataStyle.copyWith(
      color: colors.onSurfaceVariant,
    );
    return _ModePage(
      title: 'Focus modes',
      action: FilledButton.icon(
        onPressed: _edit,
        icon: const Icon(Icons.add_rounded, size: 19),
        label: const Text('New mode'),
      ),
      builder: (context, padding) => ListView(
        padding: padding,
        children: [
          if (_modes.isEmpty)
            Text('No focus modes yet.', style: metadata)
          else
            Material(
              color: colors.surfaceContainerLow,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: contentSurfaceRadius,
                side: BorderSide(color: colors.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (index, mode) in _modes.indexed) ...[
                    if (index > 0) const Divider(indent: 48, endIndent: 12),
                    ListTile(
                      leading: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Color(mode.color),
                          shape: BoxShape.circle,
                        ),
                        child: const SizedBox.square(dimension: 17),
                      ),
                      title: Text(
                        mode.name,
                        style: contentTitleStyle.copyWith(
                          color: colors.onSurface,
                        ),
                      ),
                      subtitle: mode.sections.isEmpty
                          ? null
                          : Text(
                              mode.sections
                                  .map((item) => item.label)
                                  .join(' · '),
                              style: metadata,
                            ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: colors.onSurfaceVariant,
                        size: 19,
                      ),
                      contentPadding: const EdgeInsetsDirectional.fromSTEB(
                        16,
                        2,
                        12,
                        2,
                      ),
                      minLeadingWidth: 17,
                      minTileHeight: 57,
                      focusColor: colors.primaryContainer,
                      onTap: () => _edit(mode),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _newModeId() {
  final random = Random.secure();
  final suffix = List.generate(
    12,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return 'mode-$suffix';
}

const _focusColors = <int, String>{
  0xff426651: 'Moss',
  0xff4e6c9b: 'Blue',
  0xff775d96: 'Violet',
  0xff8a6235: 'Amber',
  0xffb24f43: 'Red',
  0xff44734f: 'Fern',
  0xff4d6267: 'Slate',
  0xff884a65: 'Rose',
};

class _ModeEditor extends StatefulWidget {
  const _ModeEditor({
    required this.mode,
    required this.categories,
    required this.save,
  });

  final FocusMode? mode;
  final Map<String, String> categories;
  final Future<String?> Function(FocusMode? replacement) save;

  @override
  State<_ModeEditor> createState() => _ModeEditorState();
}

class _ModeEditorState extends State<_ModeEditor> {
  final _form = GlobalKey<FormState>();
  final _nameField = GlobalKey();
  late final _id = widget.mode?.id ?? _newModeId();
  late String _name = widget.mode?.name ?? '';
  late int _color = widget.mode?.color ?? accent.toARGB32();
  late bool _showAllCategories = widget.mode?.categories == null;
  late final Set<String> _categories = {...?widget.mode?.categories};
  late final Set<FocusSection> _sections = {
    ...widget.mode?.sections ?? {FocusSection.schedule, FocusSection.tasks},
  };
  late String? _preferredCategory = widget.mode?.preferredCategory;
  bool _dirty = false;
  bool _saving = false;
  bool _retrySave = false;
  String? _problem;

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) {
      if (_nameField.currentContext case final field?) {
        Scrollable.ensureVisible(field);
      }
      return;
    }
    final replacement = FocusMode(
      id: _id,
      name: _name.trim(),
      color: _color,
      categories: _showAllCategories ? null : _categories,
      sections: _sections,
      preferredCategory: _preferredCategory,
    );
    await _submit(replacement);
  }

  Future<void> _delete() async {
    final mode = widget.mode!;
    final confirmed = await _confirm(
      title: 'Delete ${mode.name}?',
      message: 'Remove this view from the mode menu.',
      action: 'Delete mode',
      destructive: true,
    );
    if (confirmed && mounted) await _submit(null);
  }

  Future<void> _submit(FocusMode? replacement) async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _problem = null;
    });
    final String? problem;
    try {
      problem = await widget.save(replacement);
    } on Object {
      if (!mounted) return;
      _showProblem(
        replacement == null
            ? 'The mode could not be deleted. Try again.'
            : 'The mode could not be saved. Your changes are still here.',
        retrySave: replacement != null,
      );
      return;
    }
    if (!mounted) return;
    if (problem == null) {
      Navigator.of(context).pop();
    } else {
      _showProblem(problem, retrySave: replacement != null);
    }
  }

  void _showProblem(String problem, {required bool retrySave}) {
    setState(() {
      _saving = false;
      _problem = problem;
      _retrySave = retrySave;
    });
  }

  Future<bool> _confirm({
    required String title,
    required String action,
    String? message,
    bool destructive = false,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: message == null ? null : Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError,
                    )
                  : null,
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final categories = {
      ...widget.categories,
      for (final category in {
        ...?widget.mode?.categories,
        ?widget.mode?.preferredCategory,
      })
        if (!widget.categories.containsKey(category)) category: category,
    };
    return PopScope<void>(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop &&
            !_saving &&
            _dirty &&
            await _confirm(title: 'Discard changes?', action: 'Discard') &&
            context.mounted) {
          Navigator.pop(context);
        }
      },
      child: _ModePage(
        title: widget.mode == null ? 'New focus mode' : 'Edit focus mode',
        busy: _saving,
        status: _problem,
        action: FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(
            _saving ? 'Saving…' : (_retrySave ? 'Retry save' : 'Save mode'),
          ),
        ),
        builder: (context, padding) => Form(
          key: _form,
          child: SingleChildScrollView(
            padding: padding,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: _nameField,
                  initialValue: _name,
                  decoration: _field('Mode name', colors),
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a mode name.'
                      : null,
                  onChanged: (name) {
                    _name = name;
                    _markDirty();
                  },
                ),
                const SizedBox(height: 24),
                const _SectionTitle('Accent color'),
                _ColorChoices(
                  selected: _color,
                  originalColor: widget.mode?.color,
                  onChanged: (color) => setState(() {
                    _color = color;
                    _dirty = true;
                  }),
                ),
                const SizedBox(height: 24),
                const _SectionTitle('Categories shown'),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'All categories',
                    style: contentTitleStyle.copyWith(color: colors.onSurface),
                  ),
                  value: _showAllCategories,
                  onChanged: (value) => setState(() {
                    _showAllCategories = value;
                    _dirty = true;
                  }),
                ),
                if (!_showAllCategories)
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final category in categories.entries)
                        _ModeFilter(
                          label: category.value,
                          selected: _categories.contains(category.key),
                          onChanged: (selected) => setState(() {
                            if (selected) {
                              _categories.add(category.key);
                            } else {
                              _categories.remove(category.key);
                            }
                            _dirty = true;
                          }),
                        ),
                    ],
                  ),
                const SizedBox(height: 23),
                const _SectionTitle('Tools'),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final section in FocusSection.values)
                      _ModeFilter(
                        label: section.label,
                        selected: _sections.contains(section),
                        onChanged: (selected) => setState(() {
                          if (selected) {
                            _sections.add(section);
                          } else {
                            _sections.remove(section);
                          }
                          _dirty = true;
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 24),
                const _SectionTitle('Capture'),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _preferredCategory,
                  decoration: _field('Preferred category', colors),
                  hint: const Text('No preference'),
                  items: [
                    const DropdownMenuItem(child: Text('No preference')),
                    for (final category in categories.entries)
                      DropdownMenuItem(
                        value: category.key,
                        child: Text(category.value),
                      ),
                  ],
                  onChanged: (category) => setState(() {
                    _preferredCategory = category;
                    _dirty = true;
                  }),
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 2, top: 6),
                  child: Text(
                    'Default category for new captures.',
                    style: contentMetadataStyle.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                if (widget.mode != null) ...[
                  const SizedBox(height: 17),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: _delete,
                      style: TextButton.styleFrom(
                        foregroundColor: Theme.of(context).colorScheme.error,
                      ),
                      child: const Text('Delete mode'),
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

  InputDecoration _field(String label, ColorScheme colors) => InputDecoration(
    labelText: label,
    labelStyle: TextStyle(color: colors.onSurfaceVariant),
    floatingLabelBehavior: FloatingLabelBehavior.always,
    filled: true,
    fillColor: colors.surfaceContainerLow,
    border: const OutlineInputBorder(borderRadius: _fieldRadius),
    enabledBorder: OutlineInputBorder(
      borderRadius: _fieldRadius,
      borderSide: BorderSide(color: colors.outline),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: _fieldRadius,
      borderSide: BorderSide(color: colors.primary, width: 1.5),
    ),
  );
}

const _fieldRadius = BorderRadius.all(Radius.circular(11));

class _ModeFilter extends StatelessWidget {
  const _ModeFilter({
    required this.label,
    required this.selected,
    required this.onChanged,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FilterChip(
      label: Text(label),
      selected: selected,
      selectedColor: colors.primaryContainer,
      checkmarkColor: colors.onPrimaryContainer,
      shape: contentControlShape,
      side: BorderSide(
        color: selected
            ? colors.primary.withValues(alpha: .38)
            : colors.outline,
      ),
      onSelected: onChanged,
    );
  }
}

class _ColorChoices extends StatelessWidget {
  const _ColorChoices({
    required this.selected,
    required this.onChanged,
    this.originalColor,
  });

  final int selected;
  final int? originalColor;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = {
      ..._focusColors,
      if (originalColor case final color? when !_focusColors.containsKey(color))
        color: 'Custom color',
      if (!_focusColors.containsKey(selected)) selected: 'Custom color',
    };
    return Wrap(
      spacing: 7,
      runSpacing: 7,
      children: [
        for (final color in colors.entries)
          IconButton(
            tooltip: color.value,
            isSelected: color.key == selected,
            onPressed: () => onChanged(color.key),
            style: IconButton.styleFrom(
              minimumSize: const Size.square(44),
              backgroundColor: Color(color.key),
              foregroundColor: Color(color.key).computeLuminance() > .179
                  ? Colors.black
                  : Colors.white,
            ),
            icon: const SizedBox.square(dimension: 19),
            selectedIcon: const Icon(Icons.check_rounded, size: 19),
          ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        label,
        style: sectionHeadingStyle.copyWith(
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    ),
  );
}

class _ModePage extends StatelessWidget {
  const _ModePage({
    required this.title,
    required this.action,
    required this.builder,
    this.busy = false,
    this.status,
  });

  final String title;
  final Widget action;
  final Widget Function(BuildContext, EdgeInsetsGeometry) builder;
  final bool busy;
  final String? status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final inset = width < 360 ? 16.0 : (width < 720 ? 22.0 : 32.0);
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        titleTextStyle: contentTitleStyle.copyWith(
          color: colors.onSurface,
          fontSize: 19,
          fontWeight: FontWeight.w700,
        ),
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 2,
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 660),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Focus(
                    canRequestFocus: false,
                    descendantsAreFocusable: !busy,
                    child: AbsorbPointer(
                      absorbing: busy,
                      child: builder(
                        context,
                        EdgeInsetsDirectional.fromSTEB(inset, 14, inset, 26),
                      ),
                    ),
                  ),
                ),
                const Divider(),
                if (status case final message?)
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(inset, 6, inset, 0),
                    child: Semantics(
                      container: true,
                      liveRegion: true,
                      label: message,
                      child: ExcludeSemantics(
                        child: Text(
                          message,
                          style: contentMetadataStyle.copyWith(
                            color: colors.error,
                          ),
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(inset, 8, inset, 12),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: SizedBox(
                      width: width < 720 ? double.infinity : null,
                      child: action,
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
