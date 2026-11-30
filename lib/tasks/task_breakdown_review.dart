import 'package:material_ui/material_ui.dart';

import 'task_breakdown.dart';

typedef SuggestTaskBreakdown =
    Future<({List<String> steps, String? message})> Function(
      BuildContext context, {
      required bool includeTaskNotes,
    });

Future<TaskBreakdownApproval?> showTaskBreakdownReview(
  BuildContext context, {
  required TaskBreakdownReview review,
  SuggestTaskBreakdown? onSuggest,
  bool canIncludeTaskNotes = false,
}) => showDialog<TaskBreakdownApproval>(
  context: context,
  builder: (_) => _BreakdownReview(
    review: review,
    onSuggest: onSuggest,
    canIncludeTaskNotes: canIncludeTaskNotes,
  ),
);

class _BreakdownReview extends StatefulWidget {
  const _BreakdownReview({
    required this.review,
    required this.onSuggest,
    required this.canIncludeTaskNotes,
  });

  final TaskBreakdownReview review;
  final SuggestTaskBreakdown? onSuggest;
  final bool canIncludeTaskNotes;

  @override
  State<_BreakdownReview> createState() => _BreakdownReviewState();
}

class _BreakdownReviewState extends State<_BreakdownReview> {
  late TaskBreakdownReview _review = widget.review;
  late final _fields = [
    for (final proposal in widget.review.proposals)
      TextEditingController(text: proposal.title),
  ];
  final _selected = <int>{};
  String? _error;
  String? _suggestionStatus;
  var _includeNotes = false;
  var _suggesting = false;

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  void _apply() {
    final approval = _review.approve({
      for (final index in _selected) index: _fields[index].text,
    });
    if (approval == null) {
      setState(() => _error = 'Use a distinct title for each selected step.');
      return;
    }
    Navigator.pop(context, approval);
  }

  void _addManualStep() {
    final next = _review.withManualStep();
    if (identical(next, _review)) return;
    setState(() => _addRows(next));
  }

  void _addRows(TaskBreakdownReview next) {
    _fields.addAll([
      for (final proposal in next.proposals.skip(_fields.length))
        TextEditingController(text: proposal.title),
    ]);
    _review = next;
  }

  Future<void> _suggest() async {
    final suggest = widget.onSuggest;
    if (_suggesting || suggest == null) return;
    final notes = _includeNotes;
    setState(() {
      _suggesting = true;
      _suggestionStatus = null;
    });
    try {
      final result = await suggest(context, includeTaskNotes: notes);
      if (!mounted) return;
      final displayed = _fields
          .map((field) => breakdownTitleKey(field.text))
          .toSet();
      final next = _review.withModelSteps(
        result.steps.where(
          (step) => !displayed.contains(breakdownTitleKey(step)),
        ),
        usedTaskNotes: notes,
      );
      setState(() {
        if (!identical(next, _review)) {
          _addRows(next);
        } else {
          _suggestionStatus =
              result.message ??
              (result.steps.isEmpty ? null : 'These steps are already listed.');
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _suggestionStatus = 'AI suggestions are unavailable.');
      }
    } finally {
      if (mounted) setState(() => _suggesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final review = _review;
    final hasModelSteps = review.proposals.any(
      (step) => step.source == TaskBreakdownSource.model,
    );
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      title: const Text('Break down task'),
      content: SizedBox(
        width: 390,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text(
              review.parentTitle,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            if (review.proposals.isEmpty)
              const Text('No distinct steps found in this title.'),
            for (final (index, proposal) in review.proposals.indexed)
              Row(
                children: [
                  Checkbox(
                    semanticLabel: proposal.title.isEmpty
                        ? 'Include new step'
                        : 'Include ${proposal.title}',
                    value: _selected.contains(index),
                    onChanged: (value) => setState(() {
                      if (value == true) {
                        _selected.add(index);
                      } else {
                        _selected.remove(index);
                      }
                      _error = null;
                    }),
                  ),
                  Expanded(
                    child: Semantics(
                      label: 'Subtask title',
                      child: TextField(
                        key: ValueKey('breakdown-title-$index'),
                        controller: _fields[index],
                        textCapitalization: TextCapitalization.sentences,
                        minLines: 1,
                        maxLines: 3,
                        maxLength: maxBreakdownTitleLength,
                        decoration: InputDecoration(
                          isDense: true,
                          counterText: '',
                          hintText:
                              proposal.source == TaskBreakdownSource.manual
                              ? 'Name a step'
                              : null,
                          helperText:
                              proposal.source == TaskBreakdownSource.model
                              ? 'AI suggestion'
                              : null,
                        ),
                        onChanged: (_) {
                          if (_error != null) setState(() => _error = null);
                        },
                      ),
                    ),
                  ),
                ],
              ),
            if (review.canAddManualStep ||
                (!hasModelSteps && widget.onSuggest != null))
              Wrap(
                spacing: 8,
                children: [
                  if (review.canAddManualStep)
                    TextButton(
                      onPressed: _addManualStep,
                      child: const Text('Add a step'),
                    ),
                  if (!hasModelSteps && widget.onSuggest != null)
                    TextButton(
                      onPressed: _suggesting ? null : _suggest,
                      child: Text(
                        _suggesting ? 'Suggesting…' : 'Suggest with AI',
                      ),
                    ),
                ],
              ),
            if (!hasModelSteps &&
                widget.onSuggest != null &&
                widget.canIncludeTaskNotes)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Include task notes'),
                value: _includeNotes,
                onChanged: _suggesting
                    ? null
                    : (value) => setState(() => _includeNotes = value ?? false),
              ),
            if (_suggestionStatus case final message?)
              Semantics(liveRegion: true, child: Text(message)),
            if (_error case final error?)
              Semantics(
                liveRegion: true,
                child: Text(error, style: TextStyle(color: colors.error)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(review.proposals.isEmpty ? 'Close' : 'Cancel'),
        ),
        if (review.proposals.isNotEmpty)
          FilledButton(
            onPressed: _selected.isEmpty ? null : _apply,
            child: const Text('Add selected'),
          ),
      ],
    );
  }
}
