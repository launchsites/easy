import 'dart:ui' show SemanticsAction, Tristate;

import 'package:easy/calendar_page.dart';
import 'package:easy/main.dart';
import 'package:easy/search/workspace_search_dialog.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('desktop rail keeps distinct, accessible modes when compact', (
    tester,
  ) async {
    await _openDesktop(tester, const Size(1040, 740));
    expect(find.text('Focus modes'), findsOneWidget);
    expect(find.text('All spaces'), findsOneWidget);
    expect(find.bySemanticsLabel('All spaces'), findsOneWidget);
    expect(_railControl('Notes'), findsOneWidget);
    expect(
      tester.getSize(_railControl('Notes')).height,
      greaterThanOrEqualTo(48),
    );
    expect(_railTooltip('Notes'), findsNothing);
    tester.view.physicalSize = const Size(1039, 740);
    await tester.pumpAndSettle();
    expect(find.text('Focus modes'), findsNothing);
    expect(find.text('All spaces'), findsNothing);
    expect(_railTooltip('Notes'), findsOneWidget);
    expect(
      tester.getSize(_railControl('Notes')).height,
      greaterThanOrEqualTo(44),
    );

    final modeIcons = <IconData?>{};
    for (final mode in ['Work', 'Personal', 'Study', 'Gym', 'Health']) {
      final control = find.bySemanticsLabel(mode);
      expect(control, findsOneWidget);
      expect(
        tester
            .getSemantics(control)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
      final glyph = find.descendant(
        of: _railControl(mode).hitTestable(),
        matching: find.byType(Icon),
      );
      expect(glyph, findsOneWidget);
      modeIcons.add(tester.widget<Icon>(glyph).icon);
    }
    expect(modeIcons, hasLength(5));

    await tester.tap(_railControl('Calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);
    await tester.tap(_railControl('Gym'));
    await tester.pumpAndSettle();
    final gym = tester.getSemantics(find.bySemanticsLabel('Gym'));
    expect(gym.flagsCollection.isSelected, Tristate.isTrue);
    expect(find.byType(CalendarPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings stays reachable while a short rail scrolls', (
    tester,
  ) async {
    await _openDesktop(tester, const Size(1000, 525));
    final settings = _railControl('Settings').hitTestable();
    expect(settings, findsOneWidget);
    final footer = tester.getRect(settings);
    final rail = find.ancestor(
      of: _railControl('All spaces'),
      matching: find.byType(ListView),
    );
    await tester.drag(rail, const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(_railControl('Health').hitTestable(), findsOneWidget);
    expect(tester.getRect(settings), footer);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(WorkspaceSearchDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Finder _railControl(String label) => find.ancestor(
  of: find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.label == label,
  ),
  matching: find.byType(TextButton),
);

Finder _railTooltip(String label) => find.ancestor(
  of: _railControl(label),
  matching: find.byWidgetPredicate(
    (widget) => widget is Tooltip && widget.message == label,
  ),
);

Future<void> _openDesktop(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final platform = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = platform);
  await tester.pumpWidget(
    const EasyApp(openStore: openPreferenceWorkspaceStore),
  );
  await tester.pumpAndSettle();
}
