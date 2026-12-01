import 'package:easy/capture/capture_review_sheet.dart';
import 'package:easy/quick_capture.dart';
import 'package:easy/record_editor.dart' show RecordKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('quick task submit leaves a repeat intact for review', (
    tester,
  ) async {
    const raw = 'Call Grandma every Thursday';
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var saves = 0;
    Object? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showModalBottomSheet<Object>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => QuickCapture(
                    date: DateTime(2026, 12, 1),
                    kind: RecordKind.task,
                    allowReview: true,
                    onSave: (_) async {
                      saves++;
                      return null;
                    },
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final input = find.byType(TextFormField).first;
    await tester.enterText(input, raw);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(saves, 0);
    expect(result, isNull);
    expect(find.text(raw), findsOneWidget);
    expect(
      find.textContaining('Open Capture review for this repeat'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Open capture review'));
    await tester.pumpAndSettle();
    expect((result as CaptureReviewRequest).text, raw);
    expect(saves, 0);
  });
}
