import 'package:easy/calendar_page.dart';
import 'package:easy/capture/typed_calendar_series.dart';
import 'package:easy/list_pages.dart';
import 'package:easy/quick_capture.dart';
import 'package:easy/record_editor.dart' show RecordKind;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const route = ValueKey('launch capture');
final _field = find.byType(TextFormField).first;

void main() {
  testWidgets('Calendar saves an explicitly timed title-first weekly series', (
    tester,
  ) async {
    final capture = await _setup(tester, RecordKind.event);
    await tester.enterText(
      _field,
      'Team meeting every Tuesday from 7 p.m. to 8 p.m. @UTC',
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add repeating event'), findsOneWidget);
    await _submit(tester);
    final record = capture.result as TypedCalendarSeries;
    expect(record.original.title, 'Team meeting');
    expect(record.original.start.toUtc().hour, 19);
    expect(record.original.end.toUtc().hour, 20);
    expect(record.series.rule.weekdays, [DateTime.tuesday]);
    expect(record.series.event.start.timeZoneId, isNull);
  });

  testWidgets('Calendar keeps uncertain cadence in the field without saving', (
    tester,
  ) async {
    final capture = await _setup(tester, RecordKind.event);
    const text = 'Team meeting every honour Tuesday from 7 p.m. to 8 p.m.';
    await tester.enterText(_field, text);
    await _submit(tester);
    expect(capture.result, isNull);
    expect(find.text(text), findsOneWidget);
    expect(find.textContaining('such as “every Tuesday”'), findsOneWidget);
  });

  testWidgets('Complete time range can use the contextual date directly', (
    tester,
  ) async {
    final capture = await _setup(tester, RecordKind.event);
    await tester.enterText(_field, 'Coffee 10–11am');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add event'), findsOneWidget);
    expect(find.textContaining('Mon, Nov 23'), findsOneWidget);
    await _submit(tester);
    final result = capture.result as CalendarEvent;
    expect(result.title, 'Coffee');
    expect(result.start, DateTime(2026, 11, 23, 10));
    expect(result.end, DateTime(2026, 11, 23, 11));
  });

  testWidgets(
    'a typed category overrides focus without trimming earlier slashes',
    (tester) async {
      final capture = await _setup(tester, RecordKind.task, category: 'gym');
      await tester.enterText(_field, 'Review / send feedback /Work');
      await _submit(tester);
      final result = capture.result as TaskItem;
      expect(result.title, 'Review / send feedback');
      expect(result.category, 'work');
    },
  );

  testWidgets('a typed event category survives both guided time fields', (
    tester,
  ) async {
    final capture = await _setup(tester, RecordKind.event, category: 'work');
    await tester.enterText(_field, 'Mobility check /Gym');
    await _submit(tester);
    await tester.enterText(_field, '17:30');
    await _submit(tester);
    await tester.enterText(_field, '18:15');
    await _submit(tester);
    final result = capture.result as CalendarEvent;
    expect(result.title, 'Mobility check');
    expect(result.category, 'gym');
  });

  testWidgets('One keyboard field collects only missing event values', (
    tester,
  ) async {
    final capture = await _setup(
      tester,
      RecordKind.event,
      size: const Size(320, 568),
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 270);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final editable = find.byType(EditableText);
    final titleFocus = tester.widget<EditableText>(editable).focusNode;
    await tester.enterText(_field, 'Mobility check');
    await _submit(tester);
    expect(find.text('Mon, Nov 23'), findsOneWidget);
    expect(find.text('Start time'), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget);
    final startFocus = tester.widget<EditableText>(editable).focusNode;
    expect(startFocus, isNot(same(titleFocus)));
    expect(startFocus.hasFocus, isTrue);
    await tester.enterText(_field, '17:30');
    await _submit(tester);
    expect(find.text('End time'), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget);
    final endFocus = tester.widget<EditableText>(editable).focusNode;
    expect(endFocus, isNot(same(startFocus)));
    expect(endFocus.hasFocus, isTrue);
    await tester.enterText(_field, '17:00');
    await _submit(tester);
    expect(
      find.textContaining('End time must be after the start'),
      findsOneWidget,
    );
    expect(capture.result, isNull);
    await tester.enterText(_field, '18:15');
    await _submit(tester);
    final result = capture.result as CalendarEvent;
    expect(result.title, 'Mobility check');
    expect(result.start, DateTime(2026, 11, 23, 17, 30));
    expect(result.end, DateTime(2026, 11, 23, 18, 15));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Guided landscape capture keeps its entry above the keyboard', (
    tester,
  ) async {
    final capture = await _setup(
      tester,
      RecordKind.event,
      size: const Size(568, 320),
      textScale: 2,
      includeTools: true,
    );
    await tester.enterText(_field, 'Planning session');
    final editable = find.byType(EditableText);
    final focus = tester.widget<EditableText>(editable).focusNode;
    tester.view.viewInsets = const FakeViewPadding(bottom: 145);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();

    void expectEntryVisible(String action) {
      expect(tester.getRect(_field).bottom, lessThanOrEqualTo(175));
      final button = find.byTooltip(action).hitTestable();
      expect(button, findsOneWidget);
      expect(tester.getRect(button).bottom, lessThanOrEqualTo(175));
    }

    Future<void> selectType(String label) async {
      final button = find.widgetWithText(TextButton, label);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    expect(tester.widget<EditableText>(editable).focusNode, same(focus));
    expect(focus.hasFocus, isTrue);
    expectEntryVisible('Next');
    await selectType('Task');
    await selectType('Event');
    await tester.ensureVisible(_field);
    await tester.pumpAndSettle();
    expectEntryVisible('Next');
    await tester.tap(find.byTooltip('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Start time'), findsOneWidget);
    expect(find.textContaining('Mon, Nov 23'), findsOneWidget);
    final back = find.widgetWithText(TextButton, 'Edit event text');
    expect(back.hitTestable(), findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(editable).controller.text,
      'Planning session',
    );

    await tester.enterText(_field, 'Planning session all day');
    await tester.pumpAndSettle();
    expectEntryVisible('Add event');
    await tester.tap(find.byTooltip('Add event'));
    await tester.pumpAndSettle();
    final event = capture.result as CalendarEvent;
    expect(event.title, 'Planning session');
    expect(event.start, DateTime(2026, 11, 23));
    expect(event.allDay, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a failed event save keeps its final answer and retries the same record',
    (tester) async {
      final attempts = <CalendarEvent>[];
      final capture = await _setup(
        tester,
        RecordKind.event,
        onSave: (record) async {
          attempts.add(record as CalendarEvent);
          return attempts.length == 1 ? 'Save rejected' : null;
        },
      );
      await tester.enterText(_field, 'Mobility check');
      await _submit(tester);
      await tester.enterText(_field, '17:30');
      await _submit(tester);
      await tester.enterText(_field, '18:15');
      await _submit(tester);
      expect(find.text('Save rejected'), findsOneWidget);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        '18:15',
      );
      expect(capture.result, isNull);
      await _submit(tester);
      expect(attempts, hasLength(2));
      expect(attempts.last, same(attempts.first));
      final result = capture.result as CalendarEvent;
      expect(result.start, DateTime(2026, 11, 23, 17, 30));
      expect(result.end, DateTime(2026, 11, 23, 18, 15));
    },
  );

  testWidgets(
    'Note to self preserves multiline text and mode under keyboard shortcut',
    (tester) async {
      final capture = await _setup(
        tester,
        RecordKind.note,
        category: 'gym',
        noteToSelf: true,
      );
      expect(find.text('Note to self'), findsOneWidget);
      await tester.enterText(_field, 'A thought\nKeep the good block.');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      final result = capture.result as NoteItem;
      expect(result.title, 'A thought');
      expect(result.body, 'Keep the good block.');
      expect(result.category, 'gym');
      expect(result.noteToSelf, true);
    },
  );

  testWidgets('switching capture kind transfers focus and preserves text', (
    tester,
  ) async {
    final capture = await _setup(tester, RecordKind.task);
    final editable = find.byType(EditableText);
    final original = tester.state<EditableTextState>(editable);
    final singleLineFocus = tester.widget<EditableText>(editable).focusNode;
    await tester.enterText(_field, 'First line');
    await tester.tap(find.text('Event'));
    await tester.pumpAndSettle();
    final eventInput = tester.widget<EditableText>(editable);
    expect(eventInput.controller.text, 'First line');
    expect(eventInput.focusNode, isNot(same(singleLineFocus)));
    expect(eventInput.focusNode.hasFocus, isTrue);
    await tester.tap(find.text('Note'));
    await tester.pumpAndSettle();

    expect(tester.state<EditableTextState>(editable), isNot(same(original)));
    final noteInput = tester.widget<EditableText>(editable);
    expect(noteInput.controller.text, 'First line');
    expect(noteInput.focusNode, isNot(same(eventInput.focusNode)));
    expect(noteInput.focusNode.hasFocus, isTrue);
    await tester.enterText(_field, 'First line\nSecond line');
    await tester.tap(find.byTooltip('Add note'));
    await tester.pumpAndSettle();
    final note = capture.result as NoteItem;
    expect(note.title, 'First line');
    expect(note.body, 'Second line');
  });

  testWidgets('switching away from a note can retry a failed draft cleanup', (
    tester,
  ) async {
    NoteItem? stored;
    var allowCleanup = false;
    await _setup(
      tester,
      RecordKind.note,
      onNoteDraftChanged: (draft) async {
        if (draft == null && !allowCleanup) return false;
        stored = draft;
        return true;
      },
    );
    await tester.enterText(_field, 'Keep this during cleanup');
    await tester.pumpAndSettle();
    expect(stored?.title, 'Keep this during cleanup');
    await tester.tap(find.text('Task'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(
      find.text('The draft could not be updated. Your text is still here.'),
      findsOneWidget,
    );
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      stored?.title,
    );

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    allowCleanup = true;
    await tester.tap(find.text('Discard capture'));
    await tester.pumpAndSettle();
    expect(stored, isNull);
    expect(find.byType(QuickCapture), findsNothing);
  });

  for (final (size, scale, keyboardInset) in [
    (const Size(320, 568), 1.0, 0.0),
    (const Size(320, 568), 2.0, 260.0),
    (const Size(568, 320), 2.0, 145.0),
  ]) {
    testWidgets(
      'capture type labels fit ${size.width} px at ${scale}x with every action',
      (tester) async {
        final capture = await _setup(
          tester,
          RecordKind.note,
          size: size,
          textScale: scale,
          includeTools: true,
        );
        for (final label in ['Task', 'Event', 'Note']) {
          final finder = find.text(label);
          final text = tester.renderObject<RenderParagraph>(finder);
          expect(
            text.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: label.length),
            ),
            hasLength(1),
            reason: label,
          );
          expect(
            text.getBoxesForSelection(
              TextSelection(
                baseOffset: label.length - 1,
                extentOffset: label.length,
              ),
            ),
            isNotEmpty,
            reason: '$label should remain complete',
          );
          final button = find.widgetWithText(TextButton, label);
          expect(button.hitTestable(), findsOneWidget);
          expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
        }
        for (final label in ['Record voice', 'Open capture review', 'Close']) {
          expect(find.byTooltip(label).hitTestable(), findsOneWidget);
        }

        await tester.tap(find.text('Event'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Coffee tomorrow'), findsOneWidget);
        await tester.tap(find.text('Note'));
        await tester.pumpAndSettle();
        tester.view.viewInsets = FakeViewPadding(bottom: keyboardInset);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(_field).bottom,
          lessThanOrEqualTo(size.height - keyboardInset),
        );
        const title = 'Studio résumé العربية 日本語 👩🏽‍💻';
        const body = 'One line\nA second line\nAnd a third';
        await tester.enterText(_field, '$title\n$body');
        await tester.pumpAndSettle();
        expect(find.byTooltip('Add note').hitTestable(), findsOneWidget);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        final note = capture.result as NoteItem;
        expect(note.title, title);
        expect(note.body, body);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _CaptureResult {
  Object? result;
}

Future<_CaptureResult> _setup(
  WidgetTester tester,
  RecordKind kind, {
  String? category,
  bool noteToSelf = false,
  Size size = const Size(390, 844),
  double textScale = 1,
  bool includeTools = false,
  Future<String?> Function(Object)? onSave,
  Future<bool> Function(NoteItem?)? onNoteDraftChanged,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final captured = _CaptureResult();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) {
            return TextButton(
              key: route,
              onPressed: () async {
                captured.result = await showModalBottomSheet<Object>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => QuickCapture(
                    date: DateTime(2026, 11, 23),
                    kind: kind,
                    initialCategory: category,
                    noteToSelf: noteToSelf,
                    allowVoice: includeTools,
                    allowReview: includeTools,
                    onSave: onSave,
                    onNoteDraftChanged: onNoteDraftChanged,
                  ),
                );
              },
              child: const Text('Capture'),
            );
          },
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(route));
  await tester.pumpAndSettle();
  return captured;
}

Future<void> _submit(WidgetTester tester) async {
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}
