import 'package:easy/ai/ai_chat_message.dart';
import 'package:easy/ai/workspace_chat_panel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'desktop sends from the keyboard and preserves the draft on close',
    (tester) async {
      final composer = TextEditingController();
      addTearDown(composer.dispose);
      final sent = <String>[];
      var close = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: 380,
                child: WorkspaceChatPanel(
                  messages: const [],
                  composer: composer,
                  onSend: (text) {
                    sent.add(text);
                    composer.clear();
                  },
                  onClose: () => close = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Plan my afternoon');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(sent, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(sent, ['Plan my afternoon']);
      expect(composer.text, isEmpty);

      await tester.enterText(find.byType(TextField), 'An unsent draft');
      await tester.tap(find.byTooltip('Close chat'));
      expect(close, isTrue);
      expect(composer.text, 'An unsent draft');
    },
  );

  testWidgets(
    '320 px chat keeps context and send reachable above the keyboard',
    (tester) async {
      final composer = TextEditingController();
      addTearDown(composer.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 610);
      tester.view.viewInsets = const FakeViewPadding(bottom: 255);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);

      final sent = <String>[];
      var include = false;
      var recordings = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => WorkspaceChatPanel(
              messages: const [
                AiChatMessage(
                  role: AiChatRole.user,
                  text: 'Break down my project',
                ),
                AiChatMessage(
                  role: AiChatRole.assistant,
                  text: 'Start with a short brief.',
                ),
              ],
              composer: composer,
              compact: true,
              onSend: sent.add,
              onClose: () {},
              onRecord: () => recordings++,
              includeToday: include,
              onIncludeTodayChanged: (value) => setState(() => include = value),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Start with a short brief.'), findsOneWidget);
      await tester.tap(find.text('Include today'));
      await tester.pumpAndSettle();
      expect(include, isTrue);
      await tester.tap(find.byTooltip('Record a message'));
      expect(recordings, 1);
      await tester.enterText(find.byType(TextField), 'What is next?');
      await tester.pump();
      await tester.tap(find.byTooltip('Send message'));
      expect(sent, ['What is next?']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a failed reply exposes retry and clearing needs confirmation', (
    tester,
  ) async {
    final composer = TextEditingController(text: 'A draft to keep');
    addTearDown(composer.dispose);
    var retries = 0;
    var clears = 0;
    final drafted = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceChatPanel(
            messages: const [
              AiChatMessage(role: AiChatRole.user, text: 'Hi'),
              AiChatMessage(role: AiChatRole.assistant, text: 'Hello.'),
              AiChatMessage(role: AiChatRole.user, text: 'Call the studio'),
            ],
            composer: composer,
            onSend: (_) {},
            onClose: () {},
            onClear: () => clears++,
            onRetry: () => retries++,
            onDraftItems: drafted.add,
            error: 'The connection dropped.',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    expect(retries, 1);
    Future<void> action(String label) async {
      await tester.tap(find.byTooltip('Chat actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await action('Draft items');
    expect(drafted, ['Call the studio']);

    await action('Clear conversation');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(clears, 0);

    await action('Clear conversation');
    await tester.tap(find.widgetWithText(TextButton, 'Clear conversation'));
    await tester.pumpAndSettle();
    expect(clears, 1);
    expect(composer.text, 'A draft to keep');
  });

  testWidgets(
    'resume at the latest turn and stop a voice draft without sending',
    (tester) async {
      final composer = TextEditingController(text: 'A draft to keep');
      addTearDown(composer.dispose);
      var stops = 0;
      final sent = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: WorkspaceChatPanel(
            messages: [
              for (var i = 0; i < 17; i++)
                AiChatMessage(
                  role: i.isEven ? AiChatRole.user : AiChatRole.assistant,
                  text: List.filled(i + 5, 'Earlier message $i.').join(' '),
                ),
              const AiChatMessage(
                role: AiChatRole.assistant,
                text: 'Latest reply',
              ),
            ],
            composer: composer,
            onSend: sent.add,
            onClose: () {},
            compact: true,
            busyLabel: 'Transcribing…',
            onStop: () => stops++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Latest reply').hitTestable(), findsOneWidget);
      expect(find.text('Transcribing…'), findsOneWidget);
      expect(find.text('Easy is replying…'), findsNothing);
      await tester.tap(find.byTooltip('Stop'));
      expect(stops, 1);
      expect(sent, isEmpty);
      expect(composer.text, 'A draft to keep');
    },
  );
}
