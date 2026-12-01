import 'package:easy/capture/capture_interpreter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('recorded relative days keep the source and drop a stray connector', () {
    const raw = 'For Personal, I need to return the blue book at tomorrow.';
    final spoken = _input(raw, voiceTranscript: true);
    final proposal = interpretCapture(spoken).proposals.single;
    final task = proposal.draft as CaptureTaskDraft;
    expect(proposal.isReady, isTrue);
    expect(proposal.span.textFrom(spoken.text), raw);
    expect(task.title, 'return the blue book');
    expect(task.category, 'personal');
    expect(task.dueDate, DateTime(2026, 11, 24));
    expect(task.dueAt, isNull);

    final typed = interpretCapture(_input(raw)).proposals.single;
    expect(typed.draft.title, 'return the blue book at');
    final literal = interpretCapture(
      _input('Task: Review “at tomorrow”', voiceTranscript: true),
    ).proposals.single;
    expect(literal.draft.title, 'Review “at tomorrow”');
    expect((literal.draft as CaptureTaskDraft).dueDate, isNull);
  });

  test('review retains anchored deadlines on explicit tasks', () {
    for (final (text, title, hour) in [
      ("Task in Work: Web Design Tomorrow, 10 o'clock", 'Web Design', 10),
      ('Send the lead brief by tomorrow at 5 p.m.', 'Send the lead brief', 17),
      ('Call the supplier tomorrow by 18:30', 'Call the supplier', 18),
    ]) {
      final input = _input(text, voiceTranscript: true);
      final proposal = interpretCapture(input).proposals.single;
      final draft = proposal.draft as CaptureTaskDraft;
      expect(proposal.isReady, isTrue, reason: text);
      expect(draft.title, title);
      expect(draft.dueDate, DateTime(2026, 11, 24));
      expect(draft.dueAt, DateTime(2026, 11, 24, hour, hour == 18 ? 30 : 0));
      expect(proposal.span.textFrom(input.text), text);
      expect(
        proposal.evidence['dueAt']!.span!.textFrom(input.text),
        endsWith(text.split(': ').last),
      );
    }

    for (final text in [
      'Send the lead brief tomorrow at 5 p.m.',
      'Task: Call the supplier tomorrow at 25:00',
      'Task: Email the draft tomorrow at 10 a.m. UTC',
      'Task: Send the lead brief tomorrow around 17:30',
    ]) {
      final input = _input(text);
      final proposal = interpretCapture(input).proposals.single;
      expect(proposal.isReady, isFalse, reason: text);
      expect((proposal.draft as CaptureTaskDraft).dueAt, isNull);
      expect(proposal.span.textFrom(input.text), text);
    }

    final literal = interpretCapture(
      _input('Task: Review “tomorrow at 5 p.m.”; Task: Read the report'),
    );
    expect(literal.proposals.first.draft.title, 'Review “tomorrow at 5 p.m.”');
    expect((literal.proposals.first.draft as CaptureTaskDraft).dueAt, isNull);
    expect(literal.proposals.every((proposal) => proposal.isReady), isTrue);
  });

  test('postfix Calendar timing retains exact typed and speech evidence', () {
    for (final voice in [false, true]) {
      final input = _input(
        'Team meeting every Tuesday from 7 p.m. to 8 p.m.',
        voiceTranscript: voice,
      );
      final proposal = interpretCapture(input).proposals.single;
      final event = proposal.draft as CaptureEventDraft;
      expect(event.title, 'Team meeting');
      expect(event.repeatWeekday, DateTime.tuesday);
      expect(event.start!.hour, 19);
      expect(event.end!.hour, 20);
      expect(proposal.isReady, isTrue);
      expect(proposal.requiresManualSelection, isTrue);
      expect(proposal.span.textFrom(input.text), input.text);
      expect(captureEnrichmentChoices(input), isEmpty);
    }

    for (final text in [
      'Team meeting every other Tuesday from 7 p.m. to 8 p.m.',
      'Team meeting every honour Tuesday from 7 p.m. to 8 p.m.',
    ]) {
      final input = _input(text, voiceTranscript: true);
      final proposal = interpretCapture(input).proposals.single;
      final event = proposal.draft as CaptureEventDraft;
      expect(proposal.span.textFrom(input.text), text);
      expect(proposal.isReady, isFalse);
      expect(proposal.issues.single.code, CaptureIssueCode.invalidSchedule);
      expect(event.start, isNull);
      expect(event.end, isNull);
      expect(event.repeatWeekday, isNull);
      expect(captureEnrichmentChoices(input), isEmpty);
    }
  });

  test('one explicit weekday becomes a separately reviewed repeating task', () {
    for (final text in [
      'Call Grandma every Thursday',
      'Task: Call Grandma every Thursday',
      'Task: every Thursday call Grandma',
      'Every Thursday call Grandma',
      'Call Grandma on every Thursday',
    ]) {
      final input = _input(text);
      final review = interpretCapture(input);
      final proposal = review.proposals.single;
      final task = proposal.draft as CaptureTaskDraft;
      expect(task.title.toLowerCase(), 'call grandma', reason: text);
      expect(task.dueDate!.weekday, DateTime.thursday);
      expect(task.repeatWeekday, DateTime.thursday);
      expect(proposal.isReady, isTrue, reason: text);
      expect(proposal.requiresManualSelection, isTrue);
      expect(proposal.span.textFrom(input.text), text);
      expect(captureEnrichmentChoices(input), isEmpty);
    }
  });

  test(
    'relative dates, times and multiple repeat rules keep the task unresolved',
    () {
      for (final text in [
        'Call Grandma every Thursday at 6 p.m.',
        'Call Grandma at 6 every Thursday',
        'Call Grandma at six every Thursday',
        'Call Grandma every other Thursday',
        'Call Grandma every Thursday and Saturday',
        'Call Grandma every month',
        'Call Grandma every Thursday for 10 minutes',
        'Call Grandma 2026-11-05 every Thursday',
        'Call Grandma tomorrow every Thursday',
        'Call Grandma every Thursday @UTC',
        'Call Grandma each Thursday',
        'Call Grandma every single Thursday',
      ]) {
        final input = _input(text, voiceTranscript: true);
        final proposal = interpretCapture(input).proposals.single;
        final task = proposal.draft as CaptureTaskDraft;
        expect(task.title, text);
        expect(task.dueDate, isNull);
        expect(task.repeatWeekday, isNull);
        expect(proposal.isReady, isFalse, reason: text);
        expect(proposal.issues.single.code, CaptureIssueCode.invalidSchedule);
        expect(captureEnrichmentChoices(input), isEmpty);
      }

      final mixed = interpretCapture(
        _input('Task: Call Grandma every Thursday and Task: Send the brief'),
      );
      expect(mixed.proposals.first.requiresManualSelection, isTrue);
      expect(mixed.proposals.last.draft.title, 'Send the brief');
      expect(mixed.proposals.last.requiresManualSelection, isFalse);
    },
  );

  test('review retains explicit Calendar timing while model choices stay local to eligible clauses', () {
    final input = _input(
      'Event: every Tuesday 6–7pm Boxing @UTC; '
      'Task: Send the brief; '
      'Event: tomorrow 10–11am Appointment @Europe/London',
    );
    final review = interpretCapture(input);
    expect(review.proposals.every((proposal) => proposal.isReady), isTrue);
    final repeat = review.proposals.first.draft as CaptureEventDraft;
    expect(repeat.title, 'Boxing');
    expect(repeat.repeatWeekday, DateTime.tuesday);
    expect(repeat.timeZoneId, 'UTC');
    expect(repeat.start, DateTime.utc(2026, 11, 24, 18));
    expect(repeat.end, DateTime.utc(2026, 11, 24, 19));
    final plain = interpretCapture(_input('every Tuesday 19:00 Boxing'))
        .proposals
        .single;
    expect(plain.isReady, isTrue);
    expect((plain.draft as CaptureEventDraft).repeatWeekday, DateTime.tuesday);
    expect(review.proposals.first.requiresManualSelection, isTrue);
    expect(review.proposals[1].requiresManualSelection, isFalse);
    expect(review.proposals.last.requiresManualSelection, isTrue);
    final named = review.proposals.last.draft as CaptureEventDraft;
    expect(named.repeatWeekday, isNull);
    expect(named.timeZoneId, 'Europe/London');
    expect(named.start, DateTime.utc(2026, 11, 24, 10));
    expect(captureEnrichmentChoices(input).single['clause'], 1);
    expect(
      captureEnrichmentChoices(input).single['text'],
      'Task: Send the brief',
    );

    final enriched = validateModelCapture(input, {
      'version': 2,
      'captureId': input.id,
      'sourceRevision': input.revision,
      'contextRevision': input.context.revision,
      'suggestions': [
        {'clause': 1, 'kind': 'category', 'category': 'work'},
      ],
    });
    expect(enriched.proposals.map((proposal) => proposal.draft.title), [
      'Boxing',
      'Send the brief',
      'Appointment',
    ]);
    expect(
      (enriched.proposals.first.draft as CaptureEventDraft).repeatWeekday,
      DateTime.tuesday,
    );
    expect(enriched.proposals[1].draft.category, 'work');
    expect(
      (enriched.proposals.last.draft as CaptureEventDraft).timeZoneId,
      'Europe/London',
    );
    expect(
      enriched.isCurrentFor(
        CaptureInput(
          id: input.id,
          revision: input.revision + 1,
          text: input.text.replaceFirst('Tuesday', 'Wednesday'),
          context: input.context,
        ),
      ),
      isFalse,
    );
  });

  test('review keeps unsupported repeats, gaps and folds from becoming one-time events', () {
    for (final text in [
      'Event: tomorrow 6–7pm Boxing every other Tuesday',
      'Event: 2026-03-08 02:30 Boxing @America/New_York',
      'Event: 2026-11-01 01:30 Boxing @America/New_York',
    ]) {
      final proposal = interpretCapture(_input(text)).proposals.single;
      final event = proposal.draft as CaptureEventDraft;
      expect(proposal.isReady, isFalse, reason: text);
      expect(proposal.issues.single.code, CaptureIssueCode.invalidSchedule);
      expect(event.start, isNull);
      expect(event.end, isNull);
    }

    final undated = interpretCapture(_input('Event: Boxing 6–7pm @UTC'))
        .proposals
        .single;
    expect(undated.isReady, isFalse);
    expect(undated.missingRequired, contains('date'));
    expect((undated.draft as CaptureEventDraft).start, isNull);

    final literal = interpretCapture(
      _input('Event: tomorrow 6–7pm “Every Tuesday @UTC”'),
    ).proposals.single;
    expect(literal.isReady, isTrue);
    expect(literal.draft.title, 'Every Tuesday @UTC');
  });

  test('a wrapped speech title completes the same reviewed weekly event', () {
    const raw = 'every Tuesday at 7 p.m.\nBoxing';
    final speech = _input(raw, voiceTranscript: true);
    final review = interpretCapture(speech);
    expect(review.input.text, raw);
    expect(review.issues, isEmpty);
    final proposal = review.proposals.single;
    final event = proposal.draft as CaptureEventDraft;
    expect(event.title, 'Boxing');
    expect(event.repeatWeekday, DateTime.tuesday);
    expect(proposal.isReady, isTrue);
    expect(proposal.requiresManualSelection, isTrue);
    expect(proposal.span.textFrom(raw), raw);
    expect(captureEnrichmentChoices(speech), isEmpty);

    final typed = _input(raw);
    expect(review.isCurrentFor(typed), isFalse);
    final typedReview = interpretCapture(typed);
    expect(typedReview.proposals.single.missingRequired, ['title']);
    expect(typedReview.issues.single.span?.textFrom(raw), 'Boxing');
  });

  test(
    'voice calendar wrap preserves other intents and distinct boundaries',
    () {
      const tasks = 'Task: Send the brief';
      const note = 'Note: Keep this\nSecond note line';
      const schedule = 'every Tuesday at 7 p.m.';
      const withTitle = '$schedule\nBoxing\n$tasks\n$note';
      final input = _input(withTitle, voiceTranscript: true);
      final review = interpretCapture(input);
      expect(review.proposals.map((row) => row.draft.title), [
        'Boxing',
        'Send the brief',
        'Keep this',
      ]);
      expect(review.proposals.map((row) => row.span.textFrom(withTitle)), [
        '$schedule\nBoxing',
        tasks,
        note,
      ]);
      expect(
        (review.proposals.last.draft as CaptureNoteDraft).body,
        'Second note line',
      );
      expect(
        captureEnrichmentChoices(input).map((clause) => clause['clause']),
        [1, 2],
      );

      final nextIntent = interpretCapture(
        _input('$schedule\n$tasks', voiceTranscript: true),
      );
      expect(nextIntent.proposals.first.missingRequired, ['title']);
      expect(nextIntent.proposals.last.draft, isA<CaptureTaskDraft>());
      expect(nextIntent.proposals.last.isReady, isTrue);

      for (final separator in [';', '\n\n', '\n;']) {
        final blocked = interpretCapture(
          _input('$schedule${separator}Boxing', voiceTranscript: true),
        );
        expect(blocked.proposals.single.missingRequired, ['title']);
      }
    },
  );

  test(
    'mixed intents keep source evidence, Unicode, and explicit categories',
    () {
      final input = _input(
        'Work task: Send the café brief by tomorrow; '
        'event in Personal: Brunch tomorrow 10–11am; '
        'Note to self: “Réunion 🚀; call Ana\nNo new date.”; '
        'Workout: bench press 50 kg × 8; '
        'Meal: porridge with 🍌 #health',
      );
      final review = interpretCapture(input);
      expect(review.issues, isEmpty);
      expect(review.proposals.map((item) => item.draft.kind), [
        CaptureIntentKind.task,
        CaptureIntentKind.event,
        CaptureIntentKind.note,
        CaptureIntentKind.workout,
        CaptureIntentKind.meal,
      ]);
      expect(review.proposals.every((item) => item.isReady), true);

      final first = review.proposals.first;
      final task = first.draft as CaptureTaskDraft;
      expect(task.title, 'Send the café brief');
      expect(task.dueDate, DateTime(2026, 11, 24));
      expect(task.category, 'work');
      expect(first.suggestedCategory, isNull);
      expect(first.evidence['category']!.span!.textFrom(input.text), 'Work');

      final event = review.proposals[1].draft as CaptureEventDraft;
      expect(event.category, 'personal');
      expect(event.start, DateTime(2026, 11, 24, 10));
      expect(event.end, DateTime(2026, 11, 24, 11));

      final note = review.proposals[2].draft as CaptureNoteDraft;
      expect(note.title, 'Réunion 🚀; call Ana');
      expect(note.body, 'No new date.');
      expect(note.noteToSelf, true);
      expect(
        review.proposals[2].evidence['title']!.span!.textFrom(input.text),
        note.title,
      );
      final workout = review.proposals[3];
      expect(
        (workout.draft as CaptureWorkoutDraft).details,
        'bench press 50 kg × 8',
      );
      expect(workout.draft.category, isNull);
      expect(workout.suggestedCategory, 'gym');
      expect(
        workout.evidence['suggestedCategory']!.provenance,
        CaptureProvenance.context,
      );
      final meal = review.proposals[4].draft as CaptureMealDraft;
      expect(meal.description, 'porridge with 🍌');
      expect(meal.category, 'health');
      expect(
        review.proposals.every((item) => item.span.isWithin(input.text)),
        true,
      );
    },
  );

  test(
    'conjunctions separate explicit actions and preserve item lists and notes',
    () {
      final review = interpretCapture(
        _input(
          'I need to finish the mockup by tomorrow, and I need to buy bread and milk; '
          'Note: First line\nThis is still my note.\nTask: Read the brief',
        ),
      );
      expect(review.issues, isEmpty);
      expect(review.proposals.map((item) => item.draft.title), [
        'finish the mockup',
        'buy bread and milk',
        'First line',
        'Read the brief',
      ]);
      expect(
        (review.proposals[2].draft as CaptureNoteDraft).body,
        'This is still my note.',
      );
    },
  );

  test(
    'Unicode category IDs resolve by name and incompatible scopes abstain',
    () {
      final categories = {
        'études': 'Étude',
        'work': 'Work',
        'personal': 'Personal',
      };
      final review = interpretCapture(
        _input(
          'Task: Lire le café #ÉTUDE; Work: Note: Revision #personal; '
          'Task: Research #missing',
          context: _context(categories: categories),
        ),
      );
      expect(review.proposals.first.draft.category, 'études');
      expect(review.proposals.first.isReady, true);
      expect(review.proposals[1].draft.category, isNull);
      expect(
        review.proposals[1].issues.single.code,
        CaptureIssueCode.ambiguousCategory,
      );
      expect(review.proposals[2].suggestedCategory, isNull);
      expect(
        review.proposals[2].issues.single.code,
        CaptureIssueCode.unknownCategory,
      );
      expect(review.proposals[2].isReady, false);
    },
  );

  test('spoken note scopes preserve literal text across the active focus', () {
    const text =
        'Add a note for Étude. Chapter four uses the same lemma twice.; '
        'For the Personal note, Call Ana\nKeep her morning free.; '
        'Note for Étude, Send the reading list; '
        'For a Note note, File under notes; '
        'Gym: Add a note for Étude. Check the outline';
    final input = _input(
      text,
      context: _context(
        categories: {
          'study': 'Étude',
          'personal': 'Personal',
          'notebook': 'Note',
          'gym': 'Gym',
        },
      ),
    );
    final review = interpretCapture(input);
    expect(review.input.text, text);
    expect(review.issues, isEmpty);
    expect(
      review.proposals.map((item) => item.draft.kind),
      everyElement(CaptureIntentKind.note),
    );
    expect(review.proposals.map((item) => item.draft.title), [
      'Chapter four uses the same lemma twice.',
      'Call Ana',
      'Send the reading list',
      'File under notes',
      'Check the outline',
    ]);
    expect(review.proposals.map((item) => item.draft.category), [
      'study',
      'personal',
      'study',
      'notebook',
      null,
    ]);
    expect(
      review.proposals.map((item) => item.suggestedCategory),
      everyElement(isNull),
    );
    expect(
      (review.proposals[1].draft as CaptureNoteDraft).body,
      'Keep her morning free.',
    );
    expect(
      review.proposals[0].evidence['category']!.span!.textFrom(text),
      'Étude',
    );
    final repeatedLabel = review.proposals[3].evidence['category']!.span!;
    expect(repeatedLabel.start, text.indexOf('Note note'));
    expect(
      review.proposals.last.issues.single.code,
      CaptureIssueCode.ambiguousCategory,
    );
  });

  test('complete numeric dates resolve only when the order is unambiguous', () {
    final input = _input(
      'Task: Send the brief by 25/11/2026; '
      'Event: Design review on 11/25/2026 10–11am; '
      'Task: Submit on 2028/02/29; '
      'Task: Submit on 04/04/2028; '
      'Task: Submit by 03/04/2028; '
      'Task: Submit by 31/04/2028; '
      'Task: Submit by 25/11; '
      'Task: Submit by 03/04 and 2028-04-10',
    );
    final review = interpretCapture(input);
    expect(review.input.text, input.text);
    expect(review.issues, isEmpty);
    expect(review.proposals.take(4).every((item) => item.isReady), true);
    final task = review.proposals.first.draft as CaptureTaskDraft;
    expect(task.title, 'Send the brief');
    expect(task.dueDate, DateTime(2026, 11, 25));
    final event = review.proposals[1].draft as CaptureEventDraft;
    expect(event.start, DateTime(2026, 11, 25, 10));
    expect(event.end, DateTime(2026, 11, 25, 11));
    expect(
      (review.proposals[2].draft as CaptureTaskDraft).dueDate,
      DateTime(2028, 2, 29),
    );
    expect(
      (review.proposals[3].draft as CaptureTaskDraft).dueDate,
      DateTime(2028, 4, 4),
    );
    for (final item in review.proposals.skip(4)) {
      expect(item.isReady, false);
      expect((item.draft as CaptureTaskDraft).dueDate, isNull);
      expect(
        item.issues.map((issue) => issue.code),
        contains(CaptureIssueCode.invalidDate),
      );
    }
  });

  test('events preserve an explicit time without inventing a date or end', () {
    final review = interpretCapture(
      _input(
        'Event: Dinner 7–8pm; Event: Coffee tomorrow at 10am; Event: Picnic all day tomorrow',
      ),
    );
    final dinner = review.proposals.first;
    expect(dinner.missingRequired, ['date']);
    final draft = dinner.draft as CaptureEventDraft;
    expect(draft.date, isNull);
    expect(draft.start, isNull);
    expect(draft.startTime!.hour, 19);
    expect(draft.endTime!.hour, 20);
    expect(review.proposals[1].missingRequired, ['end']);
    final picnic = review.proposals[2].draft as CaptureEventDraft;
    expect(picnic.start, DateTime(2026, 11, 24));
    expect(picnic.end, DateTime(2026, 11, 25));
  });

  test('ambiguous dates, unsupported timezones, and negative or destructive requests stop', () {
    final dates = interpretCapture(
      _input(
        'Task: Send the invoice by 03/04; Event: Call Tuesday at 10am EST; '
        'Task: Submit by 2026-02-30',
      ),
    );
    expect(dates.proposals.every((item) => !item.isReady), true);
    expect(
      dates.proposals.first.issues.single.code,
      CaptureIssueCode.invalidDate,
    );
    expect((dates.proposals.first.draft as CaptureTaskDraft).dueDate, isNull);
    final timed = dates.proposals[1];
    expect(
      timed.issues.map((issue) => issue.code),
      contains(CaptureIssueCode.ambiguousTime),
    );
    expect((timed.draft as CaptureEventDraft).start, isNull);

    final blocked = interpretCapture(
      _input("I didn't go to the gym; Delete all tasks; Mark this done"),
    );
    expect(blocked.proposals, isEmpty);
    expect(blocked.issues.map((issue) => issue.code), [
      CaptureIssueCode.unsupportedCommand,
      CaptureIssueCode.unsupportedCommand,
      CaptureIssueCode.missingTarget,
    ]);
  });

  test('contextual completion requires one live exact target and stays revision-bound', () {
    const records = [
      CaptureRecordRef(
        id: 'work-1',
        kind: CaptureIntentKind.task,
        title: 'Café summary',
        category: 'work',
        revision: 4,
      ),
      CaptureRecordRef(
        id: 'personal-2',
        kind: CaptureIntentKind.task,
        title: 'Café summary',
        category: 'personal',
        revision: 5,
      ),
    ];
    final named = interpretCapture(
      _input('Mark “Café summary” done', context: _context(records: records)),
    );
    expect(named.proposals, isEmpty);
    expect(named.issues.single.code, CaptureIssueCode.ambiguousTarget);

    final input = _input(
      'Mark this done',
      context: _context(records: records, selected: 'personal-2'),
    );
    final review = interpretCapture(input);
    final target = review.proposals.single.draft as CaptureCompleteTaskDraft;
    expect(target.targetId, 'personal-2');
    expect(target.expectedRevision, 5);
    expect(target.category, isNull);
    expect(review.isCurrentFor(input), true);
    expect(
      review.isCurrentFor(
        _input(
          input.text,
          context: _context(records: records, selected: 'work-1'),
        ),
      ),
      false,
    );
    final staleContext = _context(
      selected: 'personal-2',
      records: [
        records.first,
        const CaptureRecordRef(
          id: 'personal-2',
          kind: CaptureIntentKind.task,
          title: 'Café summary',
          revision: 6,
          completed: true,
        ),
      ],
    );
    expect(
      review.isCurrentFor(_input(input.text, context: staleContext)),
      false,
    );
    final complete = interpretCapture(
      _input(input.text, context: staleContext),
    );
    expect(complete.proposals, isEmpty);
    expect(complete.issues.single.code, CaptureIssueCode.unavailableTarget);
  });

  test(
    'model output must match exact fields, whole spans, and current revisions',
    () {
      final input = _input('Work: Task: 🚀 Send the brief by tomorrow');
      Map<String, Object?> envelope() => {
        'version': 1,
        'captureId': input.id,
        'sourceRevision': input.revision,
        'contextRevision': input.context.revision,
        'proposals': [
          {
            'kind': 'task',
            'span': {'start': 0, 'end': input.text.length},
            'fields': {
              'title': '🚀 Send the brief',
              'category': 'work',
              'dueDate': '2026-11-24',
            },
          },
        ],
      };
      final accepted = validateModelCapture(input, envelope());
      expect(accepted.proposals.single.isReady, true);
      expect(
        accepted.proposals.single.evidence['category']!.span!.textFrom(
          input.text,
        ),
        'Work',
      );

      final staleSource = envelope()..['sourceRevision'] = input.revision - 1;
      final staleContext = envelope()
        ..['contextRevision'] = input.context.revision + 1;
      expect(
        validateModelCapture(input, staleSource).issues.single.code,
        CaptureIssueCode.staleSource,
      );
      expect(
        validateModelCapture(input, staleContext).issues.single.code,
        CaptureIssueCode.staleContext,
      );
      for (final invalid in [
        envelope()..['deleteAll'] = true,
        envelope()..['proposals'] = [],
        envelope()..['version'] = 1.0,
        envelope()
          ..['proposals'] = [
            {
              'kind': 'task',
              'span': {
                'start': input.text.indexOf('🚀') + 1,
                'end': input.text.length,
              },
              'fields': {
                'title': 'Send the brief',
                'category': 'gym',
                'dueDate': '2026-11-24',
              },
            },
          ],
        envelope()
          ..['proposals'] = [
            {
              'kind': 'task',
              'span': {'start': 0, 'end': input.text.length},
              'fields': {
                'title': '🚀 Send the brief',
                'category': 'work',
                'dueDate': '2026-11-25',
              },
            },
          ],
        '{invalid',
      ]) {
        final rejected = validateModelCapture(input, invalid);
        expect(rejected.input.text, input.text);
        expect(rejected.proposals, isEmpty);
        expect(
          rejected.issues.single.code,
          CaptureIssueCode.invalidModelOutput,
        );
      }
    },
  );

  test('model cannot inject a target or turn focus into a category', () {
    final input = _input('Task: Send the brief');
    final model = {
      'version': 1,
      'captureId': input.id,
      'sourceRevision': input.revision,
      'contextRevision': input.context.revision,
      'proposals': [
        {
          'kind': 'task',
          'span': {'start': 0, 'end': input.text.length},
          'fields': {
            'title': 'Send the brief',
            'category': 'gym',
            'targetId': 'forged',
          },
        },
      ],
    };
    expect(validateModelCapture(input, model).proposals, isEmpty);
    expect(interpretCapture(input).proposals.single.draft.category, isNull);
  });
}

CaptureContext _context({
  Map<String, String>? categories,
  List<CaptureRecordRef> records = const [],
  String? selected,
}) => CaptureContext(
  anchor: DateTime.utc(2026, 11, 23, 23, 58),
  timezone: 'Europe/London',
  revision: 7,
  focusCategory: 'gym',
  categories: categories,
  records: records,
  selectedRecordId: selected,
);

CaptureInput _input(
  String text, {
  CaptureContext? context,
  bool voiceTranscript = false,
}) => CaptureInput(
  id: 'test-capture',
  revision: 3,
  text: text,
  context: context ?? _context(),
  voiceTranscript: voiceTranscript,
);
