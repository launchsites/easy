enum AiChatRole { user, assistant }

const maxAiChatMessageCharacters = 12000;
const maxAiChatWorkspaceContextCharacters = 4000;

/// The latest user message and up to eight previous turns are considered.
const maxAiChatHistoryMessages = 17;

class AiChatMessage {
  const AiChatMessage({required this.role, required this.text});

  final AiChatRole role;
  final String text;
}
