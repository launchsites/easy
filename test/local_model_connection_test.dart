import 'dart:async';
import 'dart:convert';

import 'package:easy/ai/local_model_connection.dart';
import 'package:easy/ai/local_model_connection_check.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test(
    'validates the same literal loopback route before creating transport',
    () async {
      for (final address in [
        'http://localhost:11434/v1',
        'https://127.0.0.1:11434/v1',
        'http://127.0.0.1.example.com:11434/v1',
        'http://key@127.0.0.1/v1',
        'http://127.0.0.1/v1?token=value',
        'http://127.0.0.1/v1/%2Fmodels',
      ]) {
        final result = await checkLocalModelConnection(
          address,
          createClient: () =>
              throw StateError('Unexpected transport for $address'),
        );
        expect(result.status, LocalModelConnectionStatus.invalidAddress);
      }
    },
  );

  test('probes GET models without a body, a credential or redirects', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.toString(), 'http://[::1]:8080/custom/v1/models');
      expect(request.bodyBytes, isEmpty);
      expect(request.followRedirects, false);
      expect(request.headers.keys.map((key) => key.toLowerCase()), ['accept']);
      return http.Response(
        jsonEncode({
          'data': [
            {'id': 'qwen:small'},
            {'id': 'qwen:small'},
            {'id': 'invalid\nidentifier'},
            {'id': 42},
            {'id': 'user/another-model'},
          ],
        }),
        200,
      );
    });
    final result = await checkLocalModelConnection(
      'http://[::1]:8080/custom/v1/',
      createClient: () => client,
    );
    expect(result.status, LocalModelConnectionStatus.reachable);
    expect(result.models, ['qwen:small', 'user/another-model']);
  });

  test('keeps busy, incompatible and malformed responses distinct', () async {
    for (final (status, body, expected) in [
      (503, '', LocalModelConnectionStatus.busy),
      (401, '', LocalModelConnectionStatus.authenticationRequired),
      (404, '', LocalModelConnectionStatus.listUnsupported),
      (302, '', LocalModelConnectionStatus.invalidResponse),
      (200, '<html/>', LocalModelConnectionStatus.invalidResponse),
      (200, '{"data":[]}', LocalModelConnectionStatus.reachable),
    ]) {
      final result = await checkLocalModelConnection(
        'http://127.0.0.1:11434/v1',
        createClient: () =>
            MockClient((_) async => http.Response(body, status)),
      );
      expect(result.status, expected, reason: 'HTTP $status');
    }
  });

  test('limits streamed responses and cancels a stalled connection', () async {
    final oversized = _StreamClient(
      (_) async => http.StreamedResponse(
        Stream.fromIterable([
          List.filled(48 * 1024, 0x20),
          List.filled(17 * 1024, 0x20),
        ]),
        200,
      ),
    );
    final rejected = await checkLocalModelConnection(
      'http://127.0.0.1:11434/v1',
      createClient: () => oversized,
    );
    expect(rejected.status, LocalModelConnectionStatus.invalidResponse);
    expect(oversized.closed, true);

    final never = Completer<http.StreamedResponse>();
    final stalled = _StreamClient((_) => never.future);
    final cancel = Completer<void>();
    final checking = checkLocalModelConnection(
      'http://127.0.0.1:11434/v1',
      cancelled: cancel.future,
      createClient: () => stalled,
    );
    cancel.complete();
    expect((await checking).status, LocalModelConnectionStatus.cancelled);
    expect(stalled.closed, true);

    final slow = _StreamClient((_) => never.future);
    final timedOut = await checkLocalModelConnection(
      'http://127.0.0.1:11434/v1',
      createClient: () => slow,
      timeout: const Duration(milliseconds: 20),
    );
    expect(timedOut.status, LocalModelConnectionStatus.timedOut);
    expect(slow.closed, true);
  });

  testWidgets(
    'only explicit checks run and an obsolete model list stays hidden',
    (tester) async {
      final endpoint = TextEditingController(text: 'http://127.0.0.1:1/v1');
      final model = TextEditingController();
      var calls = 0;
      final initial = Completer<LocalModelConnectionResult>();
      var cancelledFirst = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LocalModelConnectionCheck(
              baseUrl: endpoint,
              model: model,
              onModelSelected: (selected) => model.text = selected,
              check: (baseUrl, {cancelled}) async {
                calls++;
                if (calls == 1) {
                  unawaited(cancelled!.then((_) => cancelledFirst = true));
                  return initial.future;
                }
                expect(baseUrl, 'http://127.0.0.1:2/v1');
                return const LocalModelConnectionResult(
                  LocalModelConnectionStatus.reachable,
                  ['tiny'],
                );
              },
            ),
          ),
        ),
      );
      expect(calls, 0);
      await tester.tap(find.text('Check connection'));
      await tester.pump();
      expect(calls, 1);
      endpoint.text = 'http://127.0.0.1:2/v1';
      await tester.pump();
      expect(cancelledFirst, true);
      initial.complete(
        const LocalModelConnectionResult(LocalModelConnectionStatus.reachable, [
          'obsolete',
        ]),
      );
      await tester.pump();
      expect(find.text('Choose listed model'), findsNothing);
      model.text = 'stale-model';
      await tester.tap(find.text('Check connection'));
      await tester.pump();
      expect(find.text('Model ID differs from the list.'), findsOneWidget);
      await tester.tap(find.text('Choose listed model'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('tiny'));
      await tester.pumpAndSettle();
      expect(model.text, 'tiny');
      expect(find.text('Model is listed.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      endpoint.dispose();
      model.dispose();
    },
  );
}

class _StreamClient extends http.BaseClient {
  _StreamClient(this.request);

  final Future<http.StreamedResponse> Function(http.BaseRequest) request;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest input) => request(input);

  @override
  void close() => closed = true;
}
