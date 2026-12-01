import 'package:easy/capture/capture_interpreter.dart';
import 'package:easy/capture/task_category_hint.dart';
import 'package:easy/task_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'family transport from Gym keeps its original intention and missing time',
    () {
      final input = CaptureInput(
        id: 'family-capture',
        revision: 0,
        text: 'I need to take my sister to the game.',
        context: CaptureContext(
          anchor: DateTime(2026, 11, 24),
          focusCategory: 'gym',
        ),
      );
      final proposal = interpretCapture(input).proposals.single;
      expect(proposal.isReady, isTrue);
      final draft = proposal.draft as CaptureTaskDraft;
      expect(draft.category, 'personal');
      expect(draft.dueDate, isNull);
      expect(
        taskSchedulingHoldHint(draft.title)?.reason,
        TaskSchedulingHoldReason.appointmentTime,
      );
      expect(proposal.span.textFrom(input.text), input.text);
    },
  );

  test('self exercise and ordinary errands remain free of inferred holds', () {
    expect(taskSchedulingHoldHint('Go for a run'), isNull);
    expect(taskCategoryHint('Go for a run', ['gym', 'personal']), 'gym');
    expect(taskSchedulingHoldHint('Take a notebook to the studio'), isNull);
    expect(
      taskSchedulingHoldHint('Pick up my brother from hockey practice'),
      isNotNull,
    );
    expect(taskCategoryHint('Take my cousin to the game', ['gym']), isNull);
  });

  test('school transport keeps an unresolved time and family homework stays Personal', () {
    final input = CaptureInput(
      id: 'school-capture',
      revision: 0,
      text:
          'Drop off my son at school tomorrow; '
          'Help my daughter with biology homework; '
          'Plan transport for my son’s school induction; '
          'Task in Study: Help my daughter with biology homework',
      context: CaptureContext(
        anchor: DateTime(2026, 12, 1),
        focusCategory: 'gym',
      ),
    );
    final review = interpretCapture(input);
    final drafts = [
      for (final proposal in review.proposals)
        proposal.draft as CaptureTaskDraft,
    ];
    expect(review.issues, isEmpty);
    expect(drafts.map((task) => task.category), [
      'personal',
      'personal',
      'personal',
      'study',
    ]);
    expect(drafts.first.title, 'Drop off my son at school');
    expect(drafts.first.dueDate, DateTime(2026, 12, 2));
    expect(
      taskSchedulingHoldHint(drafts.first.title)?.reason,
      TaskSchedulingHoldReason.appointmentTime,
    );
    expect(
      taskSchedulingHoldHint('Pick up my daughter from day care'),
      isNotNull,
    );
    expect(taskSchedulingHoldHint(drafts[1].title), isNull);
    expect(taskSchedulingHoldHint(drafts[2].title), isNull);
    expect(taskSchedulingHoldHint('Take my son to the school library'), isNull);
    expect(
      taskCategoryHint('Go for a run with my sister', ['gym', 'personal']),
      'gym',
    );
    expect(captureEnrichmentChoices(input), isEmpty);
  });

  test('payroll from Gym stays Work and preserves an explicit override', () {
    final input = CaptureInput(
      id: 'payroll-capture',
      revision: 0,
      text:
          'Run payroll by Friday; Task in Gym: Run payroll; '
          'Process the monthly payroll tomorrow',
      context: CaptureContext(
        anchor: DateTime(2026, 12, 1),
        focusCategory: 'gym',
      ),
    );
    final review = interpretCapture(input);
    final drafts = [
      for (final proposal in review.proposals)
        proposal.draft as CaptureTaskDraft,
    ];
    expect(review.issues, isEmpty);
    expect(drafts.map((task) => task.category), ['work', 'gym', 'work']);
    expect(drafts.first.title, 'Run payroll');
    expect(drafts.first.dueDate, DateTime(2026, 12, 4));
    expect(
      review.proposals[1].evidence['category']?.provenance,
      CaptureProvenance.explicit,
    );
    expect(
      taskCategoryHint('Run payroll export unit tests', ['work', 'gym']),
      isNull,
    );
    expect(taskCategoryHint('Run website tests', ['work', 'gym']), isNull);
    expect(captureEnrichmentChoices(input), isEmpty);
  });
}
