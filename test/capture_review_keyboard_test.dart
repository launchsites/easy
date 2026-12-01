import 'dart:async';

import 'package:easy/capture/capture_interpreter.dart';
import 'package:easy/capture/capture_review_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('review and apply have separate keyboard focus targets', (
    tester,
  ) async {
    const text = 'Work: Task: Write the brief';
    final response = Completer<CaptureReview>();
    var reviewed = 0;
    var applied = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (context) => CaptureReviewSheet(
                  initialText: text,
                  drafts: const [],
                  onReview: ({draftId, required text}) {
                    reviewed++;
                    return response.future;
                  },
                  onApply: (_, selected, _) async {
                    expect(selected.single.draft.title, 'Write the brief');
                    applied++;
                    return null;
                  },
                ),
              ),
              child: const Text('Open capture'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open capture'));
    await tester.pumpAndSettle();

    Future<void> tabTo(FocusNode target) async {
      for (var tab = 0; tab < 10 && !target.hasPrimaryFocus; tab++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(FocusManager.instance.primaryFocus, same(target));
    }

    FocusNode actionFocus(String label) =>
        Focus.of(tester.element(find.text(label)));

    final reviewFocus = actionFocus('Review');
    await tabTo(reviewFocus);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(reviewed, 1);
    expect(applied, 0);

    response.complete(
      interpretCapture(
        CaptureInput(
          id: 'capture-1',
          revision: 1,
          text: text,
          context: CaptureContext(anchor: DateTime(2026, 12, 1)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final applyFocus = actionFocus('Add 1 item');
    expect(applyFocus, isNot(same(reviewFocus)));
    expect(applyFocus.hasPrimaryFocus, isFalse);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(applied, 0);

    await tabTo(applyFocus);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(applied, 1);
    expect(find.byType(CaptureReviewSheet), findsNothing);
  });
}
