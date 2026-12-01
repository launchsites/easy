import 'dart:async';

import 'package:easy/search/search.dart';
import 'package:easy/ui_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final documents = [
    for (var count = 1; count <= 24; count++)
      SearchDocument(
        key: SearchKey(SearchRecordKind.note, '$count'),
        title: 'Meeting record ${'$count'.padLeft(2, '0')}',
        body: 'An agenda and decisions from the meeting.',
      ),
  ];
  late SearchPreferences preferences;
  late SearchDocument? opened;

  Widget host({
    required FocusNode trigger,
    bool reduceMotion = false,
    List<SearchDocument>? records,
    Future<SearchIndex>? index,
    double textScale = 1,
  }) {
    final source = index ?? buildSearchIndex(records ?? documents);
    return MaterialApp(
      theme: easyTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          reduceMotion: reduceMotion,
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            focusNode: trigger,
            onPressed: () async {
              opened = await showDialog<SearchDocument>(
                context: context,
                builder: (_) => WorkspaceSearchDialog(
                  index: source,
                  preferences: preferences,
                  onPreferencesChanged: (value) => preferences = value,
                ),
              );
            },
            child: const Text('Open search'),
          ),
        ),
      ),
    );
  }

  setUp(() {
    preferences = SearchPreferences();
    opened = null;
  });

  testWidgets('keeps the query and keyboard focus while indexing', (
    tester,
  ) async {
    final trigger = FocusNode();
    addTearDown(trigger.dispose);
    final index = Completer<SearchIndex>();
    await tester.pumpWidget(host(trigger: trigger, index: index.future));
    await tester.tap(find.text('Open search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final field = find.byType(TextField);
    final input = tester.widget<TextField>(field).focusNode!;
    final filters = find.widgetWithIcon(IconButton, Icons.tune_rounded);
    expect(filters, findsOneWidget);
    expect(tester.widget<IconButton>(filters).onPressed, isNull);
    expect(input.hasPrimaryFocus, isTrue);
    final record = documents[10];
    await tester.enterText(field, record.title);
    await tester.pump(const Duration(milliseconds: 100));
    index.complete(SearchIndex.build([record]));
    await tester.pumpAndSettle();

    expect(tester.widget<IconButton>(filters).onPressed, isNotNull);
    expect(tester.widget<TextField>(field).focusNode, same(input));
    expect(tester.widget<TextField>(field).controller!.text, record.title);
    expect(input.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opened?.key, record.key);
  });

  testWidgets('search floats high and opens the highlighted keyboard result', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1120, 760);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final trigger = FocusNode();
    addTearDown(trigger.dispose);
    await tester.pumpWidget(host(trigger: trigger));

    Future<void> openDialog() async {
      trigger.requestFocus();
      await tester.pump();
      await tester.tap(find.text('Open search'));
      await tester.pumpAndSettle();
    }

    await openDialog();
    final field = find.byType(TextField);
    final input = tester.widget<TextField>(field).focusNode!;
    expect(input.hasPrimaryFocus, isTrue);
    expect(
      find.descendant(of: field, matching: find.text('Search workspace')),
      findsOneWidget,
    );
    expect(tester.getCenter(field).dy, lessThan(190));
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.tap(find.byTooltip('Search filters'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(ChoiceChip, 'Notes').hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Search filters'));
    await tester.pumpAndSettle();

    await tester.enterText(field, 'meeting');
    final ranking = SearchIndex.build(documents)
        .search(const WorkspaceSearchQuery('meeting'));
    for (var i = 0; i < 18; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    final expected = ranking[17].document;
    final result = find.text(expected.title);
    expect(result.hitTestable(), findsOneWidget);
    expect(input.hasPrimaryFocus, isTrue);
    expect(
      find.ancestor(
        of: result,
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      ),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opened?.key, expected.key);
    expect(preferences.recent, [expected.key]);
    expect(find.byType(WorkspaceSearchDialog), findsNothing);

    await openDialog();
    await tester.enterText(field, 'unknown phrase');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('No matching records.'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(WorkspaceSearchDialog), findsNothing);
    expect(trigger.hasPrimaryFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact search stays above the keyboard with reduced motion', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    final trigger = FocusNode();
    addTearDown(trigger.dispose);
    await tester.pumpWidget(host(trigger: trigger, reduceMotion: true));
    await tester.tap(find.text('Open search'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Dialog>(find.byType(Dialog)).insetAnimationDuration,
      Duration.zero,
    );

    final field = find.byType(TextField);
    await tester.enterText(field, 'meeting');
    await tester.pump(const Duration(milliseconds: 90));
    await tester.pumpAndSettle();
    final first = find.text('Meeting record 01');
    expect(first.hitTestable(), findsOneWidget);
    expect(tester.getRect(first).bottom, lessThan(268));
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(opened?.title, 'Meeting record 01');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'large-text search builds rows on demand and reveals keyboard ranks',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 680);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final trigger = FocusNode();
      addTearDown(trigger.dispose);
      final ranked = [
        for (var index = 0; index < 75; index++)
          SearchDocument(
            key: SearchKey(SearchRecordKind.note, 'rank-$index'),
            title: 'Ranked record $index',
            body: index.isEven ? 'Brief body.' : 'Longer note content ' * 14,
            date: DateTime.utc(2026, 11, 24).subtract(Duration(minutes: index)),
          ),
      ];
      await tester.pumpWidget(
        host(trigger: trigger, records: ranked, textScale: 2),
      );
      await tester.tap(find.text('Open search'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      await tester.enterText(field, 'ranked');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.text('Ranked record 0').hitTestable(), findsOneWidget);
      expect(find.text('Ranked record 49'), findsNothing);
      expect(find.text('Brief body.').hitTestable(), findsWidgets);

      // Manual scroll can leave the keyboard selection out of the cached range.
      final scroll = find.byType(CustomScrollView);
      await tester.timedDrag(
        scroll,
        const Offset(0, -1400),
        const Duration(milliseconds: 450),
      );
      await tester.pumpAndSettle();
      final last = find.text('Ranked record 49');
      await tester.scrollUntilVisible(
        last,
        380,
        scrollable: find.descendant(
          of: scroll,
          matching: find.byType(Scrollable),
        ),
      );
      expect(last.hitTestable(), findsOneWidget);
      expect(find.text('Ranked record 1'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.text('Ranked record 1').hitTestable(), findsOneWidget);
      expect(
        tester.widget<TextField>(field).focusNode!.hasPrimaryFocus,
        isTrue,
      );

      for (var offset = 1; offset < 43; offset++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('Ranked record 43').hitTestable(), findsOneWidget);
      expect(find.text('Ranked record 0'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened?.key, ranked[43].key);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keyboard keeps favourites before recent records while scrolling',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 650);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final trigger = FocusNode();
      addTearDown(trigger.dispose);
      preferences = SearchPreferences(
        favourites: documents.take(12).map((note) => note.key),
        recent: documents.skip(8).map((note) => note.key),
      );
      await tester.pumpWidget(host(trigger: trigger, textScale: 2));
      await tester.tap(find.text('Open search'));
      await tester.pumpAndSettle();
      expect(find.text('Favourites').hitTestable(), findsOneWidget);
      expect(find.text('Recent'), findsNothing);
      for (var offset = 0; offset < 12; offset++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(find.text('Meeting record 13').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened?.key, documents[12].key);
      expect(tester.takeException(), isNull);
    },
  );
}
