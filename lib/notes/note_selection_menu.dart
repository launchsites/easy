import 'package:material_ui/material_ui.dart';

import 'note_model.dart';

class NoteSelectionMenu extends StatelessWidget {
  const NoteSelectionMenu({
    required this.text,
    required this.onSelect,
    super.key,
  });

  final String text;
  final ValueChanged<NoteSelectionDraft> onSelect;

  @override
  Widget build(BuildContext context) => PopupMenuButton<NoteSelectionDraft>(
    tooltip: 'Create from selection',
    enabled: text.isNotEmpty,
    icon: const Icon(Icons.add_link_rounded, size: 20),
    onSelected: onSelect,
    itemBuilder: (_) => [
      for (final kind in NoteLinkKind.values)
        PopupMenuItem(
          value: NoteSelectionDraft(kind: kind, text: text),
          child: Text(kind.draftAction),
        ),
    ],
  );
}
