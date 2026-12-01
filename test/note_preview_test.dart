import 'package:easy/notes/note_model.dart';
import 'package:easy/notes/note_preview.dart';
import 'package:easy/ui_theme.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final (width, scale, direction) in [
    (320.0, 1.0, TextDirection.ltr),
    (320.0, 2.0, TextDirection.ltr),
    (320.0, 2.0, TextDirection.rtl),
    (720.0, 2.0, TextDirection.ltr),
    (720.0, 2.0, TextDirection.rtl),
  ]) {
    testWidgets('Markdown list markers fit at $width/$scale/$direction', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 620));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const target = NoteTarget(
        kind: NoteLinkKind.task,
        id: 'follow-up',
        title: 'Follow-up task',
      );
      const linkLabel = 'Review follow-up';
      final note = NoteItem(
        id: 'nested-list',
        title: 'Session notes',
        body: [
          for (var index = 0; index < 7; index++)
            '${'   ' * index}1. Level ${index + 1} — 東京 🌿',
          '',
          '## Imported numbering',
          '',
          '100000000. First large order number',
          '',
          '           200000000. Nested large order number',
          '',
          '                      300000000. [$linkLabel](${target.link.markdownUri})',
        ].join('\n'),
        updated: DateTime(2026),
      );
      final opened = <NoteLink>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: easyTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: Directionality(textDirection: direction, child: child!),
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: NotePreview(
                note: note,
                targets: const [target],
                onOpenLink: opened.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final markers = [
        for (final marker in ['100000000.', '200000000.', '300000000.'])
          find.text(marker),
      ];
      final markerTops = <double>[];
      for (final marker in markers) {
        expect(marker, findsOneWidget);
        final bounds = tester.getRect(marker);
        expect(bounds.left, greaterThanOrEqualTo(20));
        expect(bounds.right, lessThanOrEqualTo(width - 20));
        markerTops.add(bounds.top);
      }
      expect(markerTops, orderedEquals([...markerTops]..sort()));

      if (width == 720) {
        final firstMarker = tester.getRect(markers.first);
        final firstBody = tester.getRect(
          find.text('First large order number', findRichText: true),
        );
        expect(firstMarker.top, firstBody.top);
        expect(
          direction == TextDirection.ltr
              ? firstMarker.right < firstBody.left
              : firstBody.right < firstMarker.left,
          isTrue,
        );
      }

      final link = find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText() == linkLabel,
      );
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      final paragraph = tester.renderObject<RenderParagraph>(link);
      final firstLetter = paragraph.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 1),
      );
      await tester.tapAt(
        paragraph.localToGlobal(firstLetter.first.toRect().center),
      );
      expect(opened, [target.link]);
    }, variant: const TargetPlatformVariant({TargetPlatform.linux}));
  }
}
