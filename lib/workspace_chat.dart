part of 'main.dart';

enum _ChatActivity { replying, transcribing }

extension _WorkspaceChat on _WorkspaceState {
  Future<void> _openChat({String initialText = ''}) async {
    if (!_allows(EasyFeature.ai)) return;
    if (initialText.trim().isNotEmpty) {
      _appendChatText(initialText.trim());
    }
    _updateChat(() => _chatOpen = true);
    if (_chatLoaded || _chatLoading) return;
    _updateChat(() {
      _chatLoading = true;
      _chatError = null;
    });
    try {
      final history = await _chatHistory.read();
      if (!mounted) return;
      _updateChat(() {
        _chatMessages = history;
        _chatLoaded = true;
        if (history.lastOrNull?.role == AiChatRole.user) {
          _chatError = 'No reply was saved for the last message.';
        }
      });
    } on Object {
      if (mounted) {
        _updateChat(() => _chatError = 'Chat history could not be opened.');
      }
    } finally {
      if (mounted) _updateChat(() => _chatLoading = false);
    }
  }

  void _closeChat() {
    FocusManager.instance.primaryFocus?.unfocus();
    _updateChat(() => _chatOpen = false);
  }

  void _toggleChat() {
    if (_chatOpen) {
      _closeChat();
    } else {
      unawaited(_openChat());
    }
  }

  void _appendChatText(String text) {
    final current = _chatComposer.text.trimRight();
    final combined = current.isEmpty ? text : '$current\n$text';
    if (combined.length > maxAiChatMessageCharacters) {
      _updateChat(() => _chatError = 'This message is too long.');
      return;
    }
    _chatComposer.value = TextEditingValue(
      text: combined,
      selection: TextSelection.collapsed(offset: combined.length),
    );
  }

  void _submitChat(String text) {
    final prompt = text.trim();
    if (!_chatLoaded || _chatActivity != null || prompt.isEmpty) return;
    if (!_chatModelConfigured) {
      _updateChat(() => _chatError = 'Choose an AI model to chat.');
      return;
    }
    if (prompt.length > maxAiChatMessageCharacters) {
      _updateChat(() => _chatError = 'This message is too long.');
      return;
    }
    _chatComposer.clear();
    unawaited(
      _replyToChat(
        WorkspaceChatHistory.recent([
          ..._chatMessages,
          AiChatMessage(role: AiChatRole.user, text: prompt),
        ]),
      ),
    );
  }

  bool get _chatModelConfigured {
    final route = _ai?.settings.route;
    return route == AiRoute.api || route == AiRoute.local;
  }

  Future<void> _replyToChat(List<AiChatMessage> messages) async {
    final runtime = _ai;
    if (_chatActivity != null || !_allows(EasyFeature.ai) || runtime == null) {
      return;
    }
    final generation = ++_chatGeneration;
    final now = DateTime.now();
    final today = _chatIncludeToday ? _chatTodayContext(now) : null;
    final id = 'chat-${now.microsecondsSinceEpoch}-$generation';
    bool active() =>
        mounted && identical(runtime, _ai) && generation == _chatGeneration;
    _updateChat(() {
      _chatMessages = messages;
      _chatActivity = _ChatActivity.replying;
      _chatError = null;
    });
    try {
      await _chatHistory.save(messages);
      if (!active()) return;
      if (runtime.busy) {
        _updateChat(() => _chatError = 'Another AI request is still running.');
        return;
      }
      _chatRuntime = runtime;
      final result = await runtime.runChat(
        source: CaptureInput(
          id: id,
          revision: generation,
          text: messages.last.text,
          context: CaptureContext(anchor: now),
        ),
        messages: messages,
        workspaceContext: today,
        currentRevision: (key) => active() && key == id
            ? (sourceRevision: generation, contextRevision: 0)
            : null,
        authorize: (preview) async =>
            active() && await _authorizeInteractiveAi(context, preview.route),
      );
      if (!active()) return;
      _chatRuntime = null;
      final reply = result.value;
      if (reply == null) {
        _updateChat(() {
          _chatError =
              result.message ??
              (result.status == AiRunStatus.declined
                  ? 'Reply stopped.'
                  : 'Easy couldn’t get a reply.');
        });
        return;
      }
      final updated = WorkspaceChatHistory.recent([
        ...messages,
        AiChatMessage(role: AiChatRole.assistant, text: reply),
      ]);
      _updateChat(() => _chatMessages = updated);
      await _chatHistory.save(updated);
    } on Object {
      if (active()) {
        _updateChat(() => _chatError = 'Chat history could not be saved.');
      }
    } finally {
      if (active()) {
        _chatRuntime = null;
        _updateChat(() => _chatActivity = null);
      }
    }
  }

  void _stopChat() {
    if (_chatActivity == _ChatActivity.transcribing) {
      _voiceTranscriber.cancel();
      if (_chatRuntime case final runtime?) {
        _cloudTranscriptionGeneration++;
        runtime.cancelCurrent();
      }
    } else {
      _chatRuntime?.cancelCurrent();
    }
    _chatGeneration++;
    _chatRuntime = null;
    _updateChat(() {
      _chatError = _chatActivity == _ChatActivity.transcribing
          ? 'Transcription stopped. Your recording is in Saved drafts.'
          : 'Reply stopped.';
      _chatActivity = null;
    });
  }

  Future<void> _dictateChat() async {
    if (!_canRecordVoice || _recordingVoice || _chatActivity != null) return;
    final runtime = _ai;
    final local = _voiceConfig != null;
    if (!local && runtime?.canTranscribeVoiceInCloud != true) {
      _updateChat(() {
        _chatError = 'Set up voice transcription to dictate a message.';
      });
      return;
    }
    _recordingVoice = true;
    final generation = ++_chatGeneration;
    bool active() => mounted && generation == _chatGeneration;
    try {
      final draft = await _recordVoiceDraft(stopLabel: 'Stop and transcribe');
      if (!mounted || !active() || draft == null) return;
      _updateChat(() {
        _chatActivity = _ChatActivity.transcribing;
        _chatError = null;
      });
      final CaptureArchiveEntry? transcribed;
      if (local) {
        transcribed = await _transcribeDraft(draft);
      } else {
        _chatRuntime = runtime;
        final result = await _transcribeDraftInCloud(context, draft);
        transcribed = result.draft;
        if (active() && result.message != null) {
          _updateChat(() => _chatError = result.message);
        }
      }
      if (active() && transcribed != null) _appendChatText(transcribed.text);
    } on Object {
      if (active()) {
        _updateChat(() {
          _chatError = 'Transcription didn’t finish. Check Saved drafts.';
        });
      }
    } finally {
      _recordingVoice = false;
      if (active()) {
        _chatRuntime = null;
        _updateChat(() => _chatActivity = null);
      }
    }
  }

  Future<void> _clearChat() async {
    if (!_chatLoaded || _chatLoading || _chatActivity != null) return;
    _updateChat(() => _chatLoading = true);
    try {
      await _chatHistory.clear();
      if (!mounted) return;
      _updateChat(() {
        _chatMessages = const [];
        _chatError = null;
      });
    } on Object {
      if (mounted) {
        _updateChat(() => _chatError = 'Chat history could not be cleared.');
      }
    } finally {
      if (mounted) _updateChat(() => _chatLoading = false);
    }
  }

  String _chatTodayContext(DateTime now) {
    final today = DateUtils.dateOnly(now);
    final tomorrow = DateUtils.addDaysToDate(today, 1);
    String title(String value) => String.fromCharCodes(
      value.replaceAll(RegExp(r'\s+'), ' ').trim().runes.take(100),
    );
    final tasks = _homeDayTasks(null, _tasksInMode(null));
    final events =
        _calendarEvents(null)
            .where(
              (event) =>
                  event.start.isBefore(tomorrow) &&
                  (event.end.isAfter(today) || !event.start.isBefore(today)),
            )
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    final summary = jsonEncode({
      'localTime': now.toIso8601String(),
      'openTasks': [
        for (final task
            in tasks.where((task) => !task.done && task.isOnDay(today)).take(8))
          title(task.title),
      ],
      'calendar': [
        for (final event in events.take(8))
          {
            'title': title(event.title),
            if (event.allDay)
              'allDay': true
            else ...{
              'start': event.start.toLocal().toIso8601String(),
              'end': event.end.toLocal().toIso8601String(),
            },
          },
      ],
    });
    return summary.length <= maxAiChatWorkspaceContextCharacters
        ? summary
        : 'Local time: ${now.toIso8601String()}';
  }

  Widget _chatPanel({bool compact = false}) {
    final error =
        _chatError ??
        (_chatLoaded && !_chatModelConfigured && _chatMessages.isNotEmpty
            ? 'Choose an AI model to continue chatting.'
            : null);
    final needsVoiceSetup =
        error == 'Set up voice transcription to dictate a message.';
    final needsAiSetup =
        !_chatModelConfigured ||
        error?.contains('session token') == true ||
        error?.contains('API key') == true;
    return WorkspaceChatPanel(
      assistantName: appName,
      messages: _chatMessages,
      composer: _chatComposer,
      onSend: _submitChat,
      onClose: _closeChat,
      enabled: !_chatLoading && _chatLoaded && _chatModelConfigured,
      sending: _chatActivity == _ChatActivity.replying,
      busyLabel: _chatLoading
          ? 'Loading chat history…'
          : _chatActivity == _ChatActivity.transcribing
          ? 'Transcribing…'
          : null,
      error: error,
      onStop: _chatActivity == null ? null : _stopChat,
      onRetry: !_chatLoaded && !_chatLoading
          ? () => _openChat()
          : _chatMessages.lastOrNull?.role == AiChatRole.user &&
                _chatActivity == null &&
                _chatModelConfigured
          ? () => _replyToChat(_chatMessages)
          : null,
      onRecord: _canRecordVoice && _chatLoaded ? _dictateChat : null,
      onClear: _chatMessages.isEmpty ? null : _clearChat,
      onConfigure: needsVoiceSetup && LocalTranscriber.supported
          ? _openVoiceSettings
          : needsAiSetup || needsVoiceSetup
          ? _openAiSettings
          : null,
      configureLabel: needsVoiceSetup ? 'Set up voice' : 'Set up AI',
      onDraftItems: (text) => _openCaptureReview(text, useAiByDefault: true),
      includeToday: _chatIncludeToday,
      onIncludeTodayChanged: (next) =>
          _updateChat(() => _chatIncludeToday = next),
      compact: compact,
    );
  }
}
