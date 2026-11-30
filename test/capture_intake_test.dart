import 'package:easy/capture/capture_interpreter.dart';
import 'package:easy/capture/task_category_hint.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const choices = {'health', 'gym', 'work', 'study', 'personal'};

  test('fast category hints match clear task intent across focus modes', () {
    expect(taskCategoryHint('Go for a run before lunch', choices), 'gym');
    expect(taskCategoryHint('Find website leads', choices), 'work');
    expect(taskCategoryHint('Make social media plan', choices), 'work');
    expect(taskCategoryHint('Biology homework', choices), 'study');
    expect(taskCategoryHint('Run website tests', choices), isNull);
    expect(taskCategoryHint('Go for a run', {'work'}), isNull);
  });

  test('clear domain cues route immediately and competing cues stay open', () {
    for (final (title, category) in [
      ('Draft a customer contract for the retainer', 'work'),
      ('Summarise my lecture notes from class', 'study'),
      ('Replace my wrist wraps for my workout', 'gym'),
      ('Buy an anniversary gift for my partner', 'personal'),
      ('Email my optometrist about the letter', 'health'),
      ('Refill my prescription', 'health'),
      ('Send the client invoice for my coursework', null),
      ('Run website tests', null),
      ('Buy a gift for the team', null),
      ('Buy gym shoes for my cousin', null),
      ('Call the doctor about a client project', null),
    ]) {
      expect(taskCategoryHint(title, choices), category, reason: title);
    }
    expect(taskCategoryHint('Refill my prescription', {'work'}), isNull);
  });

  test('confirmed domain cues stay local and explicit capture scopes win', () {
    final input = CaptureInput(
      id: 'domain-routing',
      revision: 1,
      text:
          'Refill my prescription; Draft a customer contract; '
          'Task in Work: Summarise my lecture notes; '
          'Note: Review my lecture notes',
      context: CaptureContext(
        anchor: DateTime(2026, 11, 30),
        focusCategory: 'gym',
      ),
    );
    final review = interpretCapture(input);
    expect(review.proposals.map((proposal) => proposal.draft.category), [
      'health',
      'work',
      'work',
      null,
    ]);
    expect(review.proposals.first.suggestedCategory, isNull);
    expect(
      review.proposals[2].evidence['category']?.provenance,
      CaptureProvenance.explicit,
    );
    expect(review.proposals.last.draft.kind, CaptureIntentKind.note);
    expect(captureEnrichmentChoices(input).map((clause) => clause['clause']), [
      3,
    ]);
  });

  test('review keeps explicit categories and grounds workout speech', () {
    final review = interpretCapture(
      CaptureInput(
        id: 'typed',
        revision: 1,
        text: 'Go for a run; Work: task: Go for a run; After the treadmill I stretched; After that I did bench press 60kg x8,8,6; After that I did not do bench press',
        context: CaptureContext(
          anchor: DateTime(2026, 11, 24),
          focusCategory: 'study',
        ),
      ),
    );
    expect(review.proposals.map((proposal) => proposal.draft.kind), [
      CaptureIntentKind.task,
      CaptureIntentKind.task,
      CaptureIntentKind.workout,
      CaptureIntentKind.workout,
    ]);
    expect(review.proposals[0].draft.category, 'gym');
    expect(
      review.proposals[0].evidence['category']?.provenance,
      CaptureProvenance.derived,
    );
    expect(review.proposals[1].draft.category, 'work');
    expect(
      review.proposals[1].evidence['category']?.provenance,
      CaptureProvenance.explicit,
    );
    expect(review.proposals[3].draft.title, contains('60kg x8,8,6'));
    expect(review.issues, isNotEmpty);
  });
}
