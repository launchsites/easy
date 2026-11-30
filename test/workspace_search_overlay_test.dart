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

  Widget host({required FocusNode trigger, bool reduceMotion = false}) {
    final index = buildSearchIndex(documents);
    return MaterialApp(
      theme: easyTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(reduceMotion: reduceMotion),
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
                  index: index,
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
}
