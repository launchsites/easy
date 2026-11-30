import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:easy/capture/capture_interpreter.dart';

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln('Usage: offline_capture_routing CASES_JSON OUTPUT_JSON');
    exitCode = 2;
    return;
  }
  final bytes = File(args[0]).readAsBytesSync();
  final fixtures = (jsonDecode(utf8.decode(bytes)) as List)
      .cast<Map<String, dynamic>>();
  final evidence = <Map<String, Object?>>[];
  for (final fixture in fixtures) {
    final input = CaptureInput(
      id: fixture['id'] as String,
      revision: 2,
      text: fixture['text'] as String,
      context: CaptureContext(
        anchor: DateTime(2026, 11, 24, 12),
        revision: 1,
        focusCategory: fixture['focus'] as String,
        timezone: 'Europe/London',
      ),
    );
    final review = interpretCapture(input);
    final ready = [
      for (final item in review.proposals)
        if (item.isReady) item.draft,
    ];
    final expected = (fixture['expected'] as List).cast<Map<String, dynamic>>();
    final exact =
        expected.length == ready.length &&
        expected.indexed.every((pair) {
          final (index, reference) = pair;
          final draft = ready[index];
          final title = reference['title'] as String?;
          final fragments = (reference['contains'] as List? ?? [])
              .cast<String>();
          final combined =
              '${draft.title} ${draft is CaptureNoteDraft ? draft.body : ''}'
                  .toLowerCase();
          return draft.kind.name == reference['kind'] &&
              draft.category == reference['category'] &&
              (title == null || title == draft.title) &&
              fragments.every(
                (fragment) => combined.contains(fragment.toLowerCase()),
              );
        });
    evidence.add({
      'id': input.id,
      'exact_ready_drafts': exact,
      'eligible_clauses': captureEnrichmentChoices(input).length,
      'category_ids': ready.map((draft) => draft.category).toList(),
      'unexpected_ready_draft': expected.isEmpty && ready.isNotEmpty,
    });
  }
  final report = {
    'run_at_utc': DateTime.now().toUtc().toIso8601String(),
    'fixture_sha256': sha256.convert(bytes).toString(),
    'exact_ready_cases': evidence
        .where((row) => row['exact_ready_drafts'] == true)
        .length,
    'model_eligible_cases': evidence
        .where((row) => (row['eligible_clauses'] as int) > 0)
        .length,
    'unexpected_ready_cases': evidence
        .where((row) => row['unexpected_ready_draft'] == true)
        .length,
    'cases': evidence,
  };
  File(args[1]).writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(report)}\n',
  );
}
