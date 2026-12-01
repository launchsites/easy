import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'ai_chat_message.dart';

class WorkspaceChatPanel extends StatefulWidget {
  const WorkspaceChatPanel({
    required this.messages,
    required this.composer,
    required this.onSend,
    required this.onClose,
    this.onRecord,
    this.onStop,
    this.onRetry,
    this.onClear,
    this.onConfigure,
    this.onDraftItems,
    this.onIncludeTodayChanged,
    this.assistantName = 'Easy',
    this.configureLabel = 'Set up AI',
    this.includeToday = false,
    this.enabled = true,
    this.compact = false,
    this.sending = false,
    this.busyLabel,
    this.error,
    super.key,
  });

  final List<AiChatMessage> messages;
  final TextEditingController composer;
  final ValueChanged<String> onSend;
  final VoidCallback onClose;
  final VoidCallback? onRecord;
  final VoidCallback? onStop;
  final VoidCallback? onRetry;
  final VoidCallback? onClear;
  final VoidCallback? onConfigure;
  final ValueChanged<String>? onDraftItems;
  final ValueChanged<bool>? onIncludeTodayChanged;
  final String assistantName;
  final String configureLabel;
  final bool includeToday;
  final bool enabled;
  final bool compact;
  final bool sending;
  final String? busyLabel;
  final String? error;

  @override
  State<WorkspaceChatPanel> createState() => _WorkspaceChatPanelState();
}

enum _ChatAction { draftItems, clear }

class _WorkspaceChatPanelState extends State<WorkspaceChatPanel> {
  final _conversation = ScrollController();
  final _composeFocus = FocusNode(debugLabel: 'AI chat composer');

  bool get _busy => widget.sending || widget.busyLabel != null;

  @override
  void didUpdateWidget(covariant WorkspaceChatPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final latest = widget.messages.lastOrNull;
    final justSent =
        latest?.role == AiChatRole.user &&
        !identical(latest, oldWidget.messages.lastOrNull);
    final nearLatest =
        !_conversation.hasClients || _conversation.position.extentBefore < 96;
    if (justSent || (nearLatest && widget.sending != oldWidget.sending)) {
      _showLatest();
    }
  }

  @override
  void dispose() {
    _conversation.dispose();
    _composeFocus.dispose();
    super.dispose();
  }

  void _showLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_conversation.hasClients) return;
      final end = _conversation.position.minScrollExtent;
      if (_conversation.offset == end) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _conversation.jumpTo(end);
      } else {
        _conversation.animateTo(
          end,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _send() {
    final text = widget.composer.text.trim();
    if (!widget.enabled || _busy || text.isEmpty) return;
    widget.onSend(text);
  }

  KeyEventResult _composeKey(FocusNode node, KeyEvent event) {
    if (widget.compact ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        (event.logicalKey != LogicalKeyboardKey.enter &&
            event.logicalKey != LogicalKeyboardKey.numpadEnter) ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final composing = widget.composer.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) _send();
    return KeyEventResult.handled;
  }

  void _suggest(String prompt) {
    if (widget.composer.text.trim().isEmpty) {
      widget.composer.value = TextEditingValue(
        text: prompt,
        selection: TextSelection.collapsed(offset: prompt.length),
      );
    }
    _composeFocus.requestFocus();
  }

  Future<void> _clear() async {
    final clear = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear conversation?'),
        content: const Text('This removes the messages in this chat.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear conversation'),
          ),
        ],
      ),
    );
    if (mounted && clear == true && !_busy) widget.onClear?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final latestUserMessage = widget.messages.reversed
        .where((message) => message.role == AiChatRole.user)
        .firstOrNull;
    final canDraft = widget.onDraftItems != null && latestUserMessage != null;
    final canClear = widget.onClear != null && widget.messages.isNotEmpty;
    final body = ColoredBox(
      color: colors.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 8, 10),
            child: Row(
              spacing: 10,
              children: [
                const _ChatMark(),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        container: true,
                        header: true,
                        child: Text(
                          'Chat with ${widget.assistantName}',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: -.35,
                              ),
                        ),
                      ),
                      if (widget.busyLabel case final label?)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            label,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
                if (canDraft || canClear)
                  PopupMenuButton<_ChatAction>(
                    tooltip: 'Chat actions',
                    enabled: !_busy,
                    icon: const Icon(Icons.more_horiz_rounded, size: 22),
                    onSelected: (action) {
                      switch (action) {
                        case _ChatAction.draftItems:
                          widget.onDraftItems?.call(latestUserMessage!.text);
                        case _ChatAction.clear:
                          _clear();
                      }
                    },
                    itemBuilder: (context) => [
                      if (canDraft)
                        const PopupMenuItem(
                          value: _ChatAction.draftItems,
                          child: Text('Draft items'),
                        ),
                      if (canClear)
                        const PopupMenuItem(
                          value: _ChatAction.clear,
                          child: Text('Clear conversation'),
                        ),
                    ],
                  ),
                IconButton(
                  tooltip: 'Close chat',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: widget.messages.isEmpty && !widget.sending
                ? _emptyConversation(context)
                : _messages(context),
          ),
          if (widget.error case final error? when error.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
              child: Semantics(
                liveRegion: true,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            error,
                            style: TextStyle(color: colors.onErrorContainer),
                          ),
                        ),
                        if (widget.onConfigure case final configure?)
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: colors.onErrorContainer,
                            ),
                            onPressed: _busy ? null : configure,
                            child: Text(widget.configureLabel),
                          )
                        else if (widget.onRetry case final retry?)
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: colors.onErrorContainer,
                            ),
                            onPressed: _busy ? null : retry,
                            child: const Text('Retry'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          _composer(context),
        ],
      ),
    );
    if (widget.compact) return Scaffold(body: SafeArea(child: body));
    return Material(color: colors.surfaceContainerLow, child: body);
  }

  Widget _emptyConversation(BuildContext context) {
    if (_busy) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return CustomScrollView(
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const _ChatMark(size: 52),
                const SizedBox(height: 16),
                Text(
                  widget.enabled
                      ? 'What are you working on?'
                      : 'Set up AI to chat',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.7,
                  ),
                ),
                if (widget.enabled) ...[
                  const SizedBox(height: 14),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      ActionChip(
                        label: const Text('Plan my afternoon'),
                        onPressed: () => _suggest('Help me plan my afternoon.'),
                      ),
                      ActionChip(
                        label: const Text('Break down a task'),
                        onPressed: () => _suggest('Help me break down a task.'),
                      ),
                    ],
                  ),
                ] else if (widget.error == null && widget.onConfigure != null)
                  TextButton(
                    onPressed: widget.onConfigure,
                    child: Text(widget.configureLabel),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _messages(BuildContext context) {
    final count = widget.messages.length + (widget.sending ? 1 : 0);
    return SelectionArea(
      child: ListView.builder(
        controller: _conversation,
        reverse: true,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        itemCount: count,
        itemBuilder: (context, index) {
          final messageIndex = count - 1 - index;
          if (messageIndex < widget.messages.length) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: _ChatTurn(
                message: widget.messages[messageIndex],
                assistantName: widget.assistantName,
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              spacing: 10,
              children: [
                const SizedBox.square(
                  dimension: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      '${widget.assistantName} is replying…',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _composer(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Focus(
              canRequestFocus: false,
              onKeyEvent: _composeKey,
              child: TextField(
                controller: widget.composer,
                focusNode: _composeFocus,
                autofocus: !widget.compact && widget.enabled,
                autofillHints: null,
                minLines: 1,
                maxLines: 4,
                maxLength: maxAiChatMessageCharacters,
                keyboardType: TextInputType.multiline,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: 'Message ${widget.assistantName}',
                  counterText: '',
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.fromLTRB(14, 13, 14, 6),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(5, 1, 7, 6),
              child: Row(
                children: [
                  if (widget.onRecord case final record?)
                    IconButton(
                      tooltip: 'Record a message',
                      onPressed: _busy ? null : record,
                      icon: const Icon(Icons.mic_none_rounded, size: 20),
                    ),
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: widget.onIncludeTodayChanged == null
                          ? const SizedBox.shrink()
                          : Tooltip(
                              excludeFromSemantics: true,
                              message:
                                  'Share today’s tasks and calendar with AI',
                              child: FilterChip(
                                selected: widget.includeToday,
                                label: const Text(
                                  'Include today',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onSelected: _busy
                                    ? null
                                    : widget.onIncludeTodayChanged,
                                avatar: const Icon(
                                  Icons.today_outlined,
                                  size: 14,
                                ),
                                showCheckmark: false,
                                side: BorderSide(color: colors.outlineVariant),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                    ),
                  ),
                  if (_busy && widget.onStop != null)
                    IconButton.filled(
                      tooltip: 'Stop',
                      onPressed: widget.onStop,
                      icon: const Icon(Icons.stop_rounded, size: 18),
                    )
                  else
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: widget.composer,
                      builder: (context, value, _) => IconButton.filled(
                        tooltip: 'Send message',
                        onPressed:
                            widget.enabled &&
                                !_busy &&
                                value.text.trim().isNotEmpty
                            ? _send
                            : null,
                        icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatMark extends StatelessWidget {
  const _ChatMark({this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * .28),
          color: colors.primaryContainer,
        ),
        child: Icon(
          Icons.auto_awesome_outlined,
          size: size * .54,
          color: colors.onPrimaryContainer,
        ),
      ),
    );
  }
}

class _ChatTurn extends StatelessWidget {
  const _ChatTurn({required this.message, required this.assistantName});

  final AiChatMessage message;
  final String assistantName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.bodyMedium?.copyWith(height: 1.55);
    if (message.role == AiChatRole.user) {
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: FractionallySizedBox(
          widthFactor: .88,
          alignment: AlignmentDirectional.centerEnd,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: const BorderRadius.all(Radius.circular(16)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                child: Semantics(
                  label: 'You',
                  child: Text(
                    message.text,
                    style: style?.copyWith(color: colors.onPrimaryContainer),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        const _ChatMark(size: 26),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                assistantName,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(message.text, style: style),
            ],
          ),
        ),
      ],
    );
  }
}
