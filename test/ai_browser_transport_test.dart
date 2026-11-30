@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:easy/ai/provider/ai_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

@JS('window.fetch')
external JSFunction get _fetch;

@JS('window.fetch')
external set _fetch(JSFunction function);

void main() {
  final gateway = Uri.parse('https://gateway.test/v1/chat/completions');

  test('browser POST omits cookies, referrer, caching and redirects', () async {
    final original = _fetch;
    addTearDown(() => _fetch = original);
    final client = createAiProviderHttpClient();
    addTearDown(client.close);
    late (String, web.RequestInit) called;
    _fetch = ((JSString url, web.RequestInit init) {
      called = (url.toDart, init);
      return Future.value(web.Response('draft'.toJS)).toJS;
    }).toJS;

    final reply = await client.send(
      http.AbortableRequest('POST', gateway)
        ..body = '{"model":"fixture"}'
        ..headers['authorization'] = 'Bearer fixture-token',
    );
    expect(await reply.stream.bytesToString(), 'draft');
    final (url, init) = called;
    expect(url, gateway.toString());
    expect(init.credentials, 'omit');
    expect(init.redirect, 'error');
    expect(init.cache, 'no-store');
    expect(init.mode, 'cors');
    expect(init.referrerPolicy, 'no-referrer');
    expect(
      web.Headers(init.headers).get('authorization'),
      'Bearer fixture-token',
    );
    expect(web.Headers(init.headers).get('cookie'), isNull);
  });

  test(
    'browser POST aborts and the transport rejects insecure endpoints',
    () async {
      final original = _fetch;
      addTearDown(() => _fetch = original);
      final client = createAiProviderHttpClient();
      addTearDown(client.close);
      final started = Completer<web.AbortSignal>();
      final response = Completer<web.Response>();
      _fetch = ((JSString _, web.RequestInit init) {
        final signal = init.signal!;
        signal.onabort = ((web.Event _) {
          response.completeError(StateError('Synthetic Fetch abort'));
        }).toJS;
        started.complete(signal);
        return response.future.toJS;
      }).toJS;
      await expectLater(
        client.send(http.Request('POST', gateway.replace(scheme: 'http'))),
        throwsA(isA<http.ClientException>()),
      );
      expect(started.isCompleted, isFalse);

      final cancel = Completer<void>();
      final request = client.send(
        http.AbortableRequest('POST', gateway, abortTrigger: cancel.future),
      );
      final ends = expectLater(
        request,
        throwsA(isA<http.RequestAbortedException>()),
      );
      final signal = await started.future;
      expect(signal.aborted, isFalse);
      cancel.complete();
      await ends;
      expect(signal.aborted, isTrue);
    },
  );
}
