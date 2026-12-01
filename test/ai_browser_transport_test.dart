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

  test('cancelling a pending body read releases Fetch immediately', () async {
    final original = _fetch;
    addTearDown(() => _fetch = original);
    final client = createAiProviderHttpClient();
    addTearDown(client.close);
    final fixture = _StalledBody();
    addTearDown(fixture.finish);
    _fetch = fixture.fetch;

    final reply = await client.send(http.Request('POST', gateway));
    final subscription = reply.stream.listen((_) => fail('Unexpected data.'));
    await fixture.reading.future.timeout(const Duration(seconds: 2));
    await subscription.cancel().timeout(const Duration(seconds: 2));

    expect(fixture.signal.aborted, isTrue);
    expect(fixture.cancelled, isTrue);
    expect(fixture.body.locked, isFalse);
  });

  test('closing before a body listener claims it releases Fetch', () async {
    final original = _fetch;
    addTearDown(() => _fetch = original);
    final client = createAiProviderHttpClient();
    addTearDown(client.close);
    final fixture = _StalledBody();
    addTearDown(fixture.finish);
    _fetch = fixture.fetch;

    final reply = await client.send(http.Request('POST', gateway));
    client.close();
    client.close();

    expect(fixture.signal.aborted, isTrue);
    expect(fixture.cancelled, isTrue);
    expect(fixture.body.locked, isFalse);
    await expectLater(
      reply.stream.bytesToString(),
      throwsA(isA<http.RequestAbortedException>()),
    );
  });
}

class _StalledBody {
  final reading = Completer<void>();
  final _stall = Completer<JSAny?>();
  late web.ReadableStreamDefaultController _controller;
  late web.AbortSignal signal;
  var cancelled = false;

  late final body = web.ReadableStream(
    {
          'start': ((web.ReadableStreamDefaultController controller) {
            _controller = controller;
          }).toJS,
          'pull': ((web.ReadableStreamDefaultController _) {
            if (!reading.isCompleted) reading.complete();
            return _stall.future.toJS;
          }).toJS,
          'cancel': ((JSAny? _) {
            cancelled = true;
            return _stall.future.toJS;
          }).toJS,
        }.jsify()!
        as JSObject,
    web.QueuingStrategy(highWaterMark: 0),
  );

  JSFunction get fetch => ((JSString _, web.RequestInit init) {
    signal = init.signal!;
    return Future.value(web.Response(body)).toJS;
  }).toJS;

  void finish() {
    if (!cancelled) _controller.close();
    _stall.complete(null);
  }
}
