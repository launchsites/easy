import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'ai_chat_message.dart';

/// Recent conversations stay in this installation's preferences, outside the
/// workspace's sync and export data. Reuse one instance across panel openings.
class WorkspaceChatHistory {
  WorkspaceChatHistory(this._preferences);

  static const _key = 'easy.ai.chat.v1';
  static const _messageLimit = 50;
  static const _textLimit = 120000;
  // Escaped control characters can occupy six JSON code units each.
  static const _encodedLimit = _textLimit * 6 + 4096;
  static final _roles = AiChatRole.values.asNameMap();

  final SharedPreferencesAsync _preferences;
  Future<void> _pending = Future.value();

  Future<List<AiChatMessage>> read() async {
    await _pending;
    try {
      final stored = await _preferences.getString(_key);
      if (stored == null || stored.length > _encodedLimit) return const [];
      final decoded = jsonDecode(stored);
      if (decoded case {
        'version': 1,
        'messages': final List<Object?> entries,
      }) {
        final messages = <AiChatMessage>[];
        final start = entries.length - _messageLimit;
        for (final entry in entries.skip(start > 0 ? start : 0)) {
          if (entry case {
            'role': final String name,
            'text': final String text,
          }) {
            final role = _roles[name];
            if (role != null && _validText(text)) {
              messages.add(AiChatMessage(role: role, text: text));
            }
          }
        }
        return List.unmodifiable(recent(messages));
      }
    } on FormatException {
      // Keep damaged data until the user replaces or clears the conversation.
    } on TypeError {
      // A different value type in preferences is also unreadable as chat.
    }
    return const [];
  }

  Future<void> save(Iterable<AiChatMessage> messages) async {
    final snapshotMessages = recent(messages.toList(growable: false));
    if (snapshotMessages.isEmpty) return clear();
    final snapshot = jsonEncode({
      'version': 1,
      'messages': [
        for (final message in snapshotMessages)
          {'role': message.role.name, 'text': message.text},
      ],
    });
    await _enqueue(() => _preferences.setString(_key, snapshot));
  }

  Future<void> clear() => _enqueue(() => _preferences.remove(_key));

  Future<void> _enqueue(Future<void> Function() operation) {
    final write = _pending.then((_) => operation());
    // Report this operation's error without stopping later saves or a clear.
    _pending = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  static bool _validText(String text) =>
      text.length <= maxAiChatMessageCharacters && text.trim().isNotEmpty;

  static List<AiChatMessage> recent(List<AiChatMessage> messages) {
    var start = messages.length;
    var remainingText = _textLimit;
    while (start > 0 && messages.length - start < _messageLimit) {
      final text = messages[start - 1].text;
      if (!_validText(text)) {
        throw const FormatException('Invalid chat message for local history.');
      }
      if (text.length > remainingText) break;
      remainingText -= text.length;
      start--;
    }
    return messages.sublist(start);
  }
}
