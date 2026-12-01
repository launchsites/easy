import 'dart:async';
import 'dart:convert';

import 'package:easy/ai/ai_runtime.dart';
import 'package:easy/capture/capture_interpreter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'paid chat sends plain-text turns and only explicitly shared context',
    () async {
      final requests = <http.Request>[];
      final store = _Store();
      final runtime = store.runtime((request) async {
        requests.add(request);
        return _reply('  Choose the quieter slot.\nThen take a break.  ');
      });
      addTearDown(runtime.dispose);
      expect(
        await runtime.saveSettings(_paid, apiKey: _token),
        AiSettingsSaveStatus.saved,
      );
      final inputs = [_user('What should I do first?')];
      final first = await _chat(runtime, inputs);
      expect(first.status, AiRunStatus.ready);
      expect(first.source, AiRoute.api);
      expect(first.value, 'Choose the quieter slot.\nThen take a break.');

      inputs.addAll([_assistant(first.value!), _user('Why that one?')]);
      final second = await _chat(
        runtime,
        inputs,
        workspaceContext: 'My shared schedule excerpt',
        authorize: (preview) async {
          expect(preview.fields, {
            'action': 'chat',
            'includesWorkspaceContext': true,
          });
          return true;
        },
      );
      expect(second.status, AiRunStatus.ready);
      expect(requests, hasLength(2));
      for (final request in requests) {
        expect(
          request.url.toString(),
          'https://provider.example/v1/chat/completions',
        );
        expect(request.headers['authorization'], 'Bearer $_token');
        expect(request.followRedirects, isFalse);
        final body = _body(request);
        expect(body.containsKey('response_format'), isFalse);
        expect(body['max_completion_tokens'], 128);
        expect(body['stream'], isFalse);
        expect(request.body, isNot(contains('private source identifier')));
        expect(request.body, isNot(contains('private workspace record')));
      }
      final initial = _messages(requests.first);
      expect(initial.map((message) => message['role']), ['system', 'user']);
      expect(initial.last['content'], inputs.first.text);
      final continued = _messages(requests.last);
      expect(continued.map((message) => message['role']), [
        'system',
        'user',
        'assistant',
        'user',
      ]);
      expect(continued[2]['content'], first.value);
      expect(continued.last['content'], contains('My shared schedule excerpt'));
      expect(continued.last['content'], endsWith('Why that one?'));
      expect(runtime.budget.committedMicros, 20);
      expect(store.state!.value, isNot(contains('quieter slot')));
      expect(store.state!.value, isNot(contains('schedule excerpt')));
    },
  );

  test(
    'local chat omits older pairs at the configured request limit',
    () async {
      http.Request? sent;
      final runtime = _Store().runtime((request) async {
        sent = request;
        return _reply('A local reply.');
      });
      addTearDown(runtime.dispose);
      expect(
        await runtime.saveSettings(
          const AiRuntimeSettings(
            route: AiRoute.local,
            localModel: 'fixture-local',
            localCaptureJsonSchema: true,
            confirmLocal: false,
            maxInputTokens: 650,
            maxOutputTokens: 80,
          ),
        ),
        AiSettingsSaveStatus.saved,
      );
      final outcome = await _chat(runtime, [
        _assistant('Orphaned response'),
        _user('The old message ${'🌍' * 120}'),
        _assistant('The old response'),
        _user('The recent question'),
        _assistant('The recent reply'),
        _user('An unmatched draft'),
        _user('My next question'),
      ], authorize: (_) async => fail('Local confirmation is disabled.'));
      expect(outcome.status, AiRunStatus.ready);
      expect(outcome.source, AiRoute.local);
      expect(
        sent!.url.toString(),
        'http://127.0.0.1:11434/v1/chat/completions',
      );
      expect(sent!.headers['authorization'], isNull);
      expect(_body(sent!)['max_tokens'], 80);
      expect(_body(sent!).containsKey('response_format'), isFalse);
      expect(_messages(sent!).skip(1).map((message) => message['content']), [
        'The recent question',
        'The recent reply',
        'My next question',
      ]);

      sent = null;
      final oversized = await _chat(runtime, [_user('🌍' * 120)]);
      expect(oversized.status, AiRunStatus.blocked);
      expect(oversized.message, contains('request limit'));
      expect(sent, isNull);
    },
  );

  test(
    'offline, allowance, and stale fences block chat before it sends',
    () async {
      final store = _Store();
      final runtime = store.runtime((_) async => fail('Chat must not send.'));
      addTearDown(runtime.dispose);
      final messages = [_user('Hello')];
      final offline = await _chat(runtime, messages);
      expect(offline.status, AiRunStatus.blocked);
      expect(offline.message, contains('Choose a local model or API'));

      expect(
        await runtime.saveSettings(_paid, apiKey: _token),
        AiSettingsSaveStatus.saved,
      );
      var current = true;
      final stale = await _chat(
        runtime,
        messages,
        currentRevision: (_) => current ? _revision : null,
        authorize: (_) async {
          current = false;
          return true;
        },
      );
      expect(stale.status, AiRunStatus.stale);
      expect(runtime.budget.committedMicros, 0);

      expect(
        await runtime.saveSettings(_limited, apiKey: _token),
        AiSettingsSaveStatus.saved,
      );
      final limited = await _chat(
        runtime,
        messages,
        authorize: (_) async => fail('Allowance is checked first.'),
      );
      expect(limited.status, AiRunStatus.blocked);
      expect(limited.message, contains('allowance'));
      expect(runtime.budget.committedMicros, 0);
    },
  );

  test('cancelling suppresses the reply and releases the chat lane', () async {
    final dispatched = Completer<void>();
    final delayedReply = Completer<http.Response>();
    final runtime = _Store().runtime((_) {
      dispatched.complete();
      return delayedReply.future;
    });
    addTearDown(runtime.dispose);
    expect(
      await runtime.saveSettings(_paid, apiKey: _token),
      AiSettingsSaveStatus.saved,
    );
    final pending = _chat(runtime, [_user('A question')]);
    await dispatched.future;
    final busy = await _chat(runtime, [_user('Another question')]);
    expect(busy.status, AiRunStatus.busy);
    runtime.cancelCurrent();
    final outcome = await pending;
    delayedReply.complete(_reply('Late reply'));
    expect(outcome.status, AiRunStatus.declined);
    expect(outcome.value, isNull);
    expect(runtime.busy, isFalse);
  });

  test(
    'invalid model text returns a readable failure without a reply',
    () async {
      final runtime = _Store().runtime(
        (_) async => _reply('Reply with \u0000 in it'),
      );
      addTearDown(runtime.dispose);
      expect(
        await runtime.saveSettings(_paid, apiKey: _token),
        AiSettingsSaveStatus.saved,
      );
      final result = await _chat(runtime, [_user('Hello')]);
      expect(result.status, AiRunStatus.blocked);
      expect(result.value, isNull);
      expect(
        result.message,
        'The model did not return a chat reply. Try again.',
      );
    },
  );
}

const _token = 'synthetic-chat-key';
const _paid = AiRuntimeSettings(
  route: AiRoute.api,
  apiBaseUrl: 'https://provider.example/v1',
  apiModel: 'fixture-chat',
  monthlyCapMicros: 1000000,
  inputMicrosPerMillion: 1000000,
  outputMicrosPerMillion: 1000000,
  maxOutputTokens: 128,
);
const _limited = AiRuntimeSettings(
  route: AiRoute.api,
  apiBaseUrl: 'https://provider.example/v1',
  apiModel: 'fixture-chat',
  monthlyCapMicros: 1,
  inputMicrosPerMillion: 1000000,
  outputMicrosPerMillion: 1000000,
);
const _revision = (sourceRevision: 1, contextRevision: 2);

AiChatMessage _user(String text) =>
    AiChatMessage(role: AiChatRole.user, text: text);

AiChatMessage _assistant(String text) =>
    AiChatMessage(role: AiChatRole.assistant, text: text);

Future<AiRuntimeOutcome<String>> _chat(
  AiRuntime runtime,
  List<AiChatMessage> messages, {
  AiRevisionLookup? currentRevision,
  AiAuthorize? authorize,
  String? workspaceContext,
}) => runtime.runChat(
  source: CaptureInput(
    id: 'private source identifier',
    revision: _revision.sourceRevision,
    text: 'private workspace record',
    context: CaptureContext(
      anchor: DateTime(2026, 12, 1),
      revision: _revision.contextRevision,
    ),
  ),
  messages: messages,
  currentRevision: currentRevision ?? (_) => _revision,
  authorize: authorize ?? (_) async => true,
  workspaceContext: workspaceContext,
);

http.Response _reply(String message) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {'content': message},
        'finish_reason': 'stop',
      },
    ],
    'usage': {'prompt_tokens': 8, 'completion_tokens': 2},
  }),
  200,
  headers: {'content-type': 'application/json'},
);

Map<String, Object?> _body(http.Request request) =>
    jsonDecode(request.body) as Map<String, Object?>;

List<Map<String, Object?>> _messages(http.Request request) =>
    (_body(request)['messages'] as List).cast<Map<String, Object?>>();

class _Store {
  AiStoredState? state;

  AiRuntime runtime(Future<http.Response> Function(http.Request) send) {
    final transport = MockClient(send);
    addTearDown(transport.close);
    return AiRuntime(
      read: () async => state,
      compareAndSwap: (expected, value) async {
        if ((state?.revision ?? 0) != expected) return null;
        final revision = expected + 1;
        state = AiStoredState(revision: revision, value: value);
        return revision;
      },
      transport: transport,
      clock: () => DateTime.utc(2026, 12, 1),
    );
  }
}
