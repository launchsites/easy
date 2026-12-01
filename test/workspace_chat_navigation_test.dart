import 'package:easy/ai/ai_chat_message.dart';
import 'package:easy/ai/workspace_chat_history.dart';
import 'package:easy/ai/workspace_chat_panel.dart';
import 'package:easy/main.dart';
import 'package:easy/quick_capture.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  final panel = find.byType(WorkspaceChatPanel);

  Future<void> openWorkspace(WidgetTester tester, Size size) async {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await WorkspaceChatHistory(SharedPreferencesAsync()).save(const [
      AiChatMessage(role: AiChatRole.user, text: 'What should I do first?'),
      AiChatMessage(
        role: AiChatRole.assistant,
        text: 'Start with the schedule.',
      ),
    ]);
    await tester.pumpWidget(
      EasyApp(
        openStore: ({required preferences, required readLegacy}) =>
            openPreferenceWorkspaceStore(
              preferences: preferences,
              readLegacy: () async => WorkspaceSnapshot(
                workspaceJson: WorkspaceData(
                  events: [],
                  tasks: [],
                  notes: [],
                ).encode(),
                gymSessionJson: const [],
                workoutPlanJson: const [],
              ),
            ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('Ask Easy docks beside the workspace and restores history', (
    tester,
  ) async {
    await openWorkspace(tester, const Size(1440, 900));
    final ask = find.widgetWithText(TextButton, 'Ask Easy');
    await tap(tester, ask);
    expect(panel, findsOneWidget);
    expect(tester.getTopLeft(panel).dx, greaterThan(1000));
    expect(find.text('Start with the schedule.'), findsOneWidget);
    expect(tester.widget<WorkspaceChatPanel>(panel).includeToday, isFalse);

    await tap(tester, find.text('Calendar').hitTestable());
    expect(panel, findsOneWidget);
    await tap(tester, ask);
    expect(panel, findsNothing);
    await tap(tester, ask);
    expect(find.text('Start with the schedule.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile Ask Easy carries typed text into full-screen chat', (
    tester,
  ) async {
    await openWorkspace(tester, const Size(320, 680));
    await tap(tester, find.byTooltip('Add item'));
    final quickCapture = find.byType(QuickCapture);
    final field = find.descendant(
      of: quickCapture,
      matching: find.byType(TextField),
    );
    await tester.enterText(field.first, 'Help me plan tomorrow');
    await tester.pump();
    await tap(tester, find.widgetWithText(TextButton, 'Ask Easy'));
    final chat = tester.widget<WorkspaceChatPanel>(panel);
    expect(chat.compact, isTrue);
    expect(chat.composer.text, 'Help me plan tomorrow');
    expect(tester.getSize(panel).width, 320);
    await tap(tester, find.byTooltip('Close chat'));
    await tap(tester, find.byTooltip('Add item'));
    await tap(tester, find.widgetWithText(TextButton, 'Ask Easy'));
    expect(
      tester.widget<WorkspaceChatPanel>(panel).composer.text,
      'Help me plan tomorrow',
    );
    expect(tester.takeException(), isNull);
  });
}
