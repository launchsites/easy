import 'dart:async';
import 'dart:js_interop';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

http.Client createClient() => _BrowserAiClient();

/// Fetch sends only the explicitly approved authorization header. In
/// particular, an on-origin gateway does not receive browser cookies.
class _BrowserAiClient extends http.BaseClient {
  final _active = <web.AbortController>{};
  var _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed || request.method != 'POST' || request.url.scheme != 'https') {
      throw http.ClientException('Browser AI requires an HTTPS gateway.');
    }
    final controller = web.AbortController();
    _active.add(controller);
    if (request case http.Abortable(:final abortTrigger?)) {
      unawaited(abortTrigger.then((_) => _abort(controller)));
    }
    try {
      final bytes = await request.finalize().toBytes();
      final response = await web.window
          .fetch(
            request.url.toString().toJS,
            web.RequestInit(
              method: 'POST',
              body: bytes.toJS,
              mode: 'cors',
              credentials: 'omit',
              redirect: 'error',
              cache: 'no-store',
              referrerPolicy: 'no-referrer',
              headers: request.headers.jsify()! as web.HeadersInit,
              signal: controller.signal,
            ),
          )
          .toDart;
      final reader =
          response.body?.getReader() as web.ReadableStreamDefaultReader?;
      if (reader == null) _active.remove(controller);
      return http.StreamedResponse(
        reader == null ? const Stream.empty() : _readBody(reader, controller),
        response.status,
        contentLength: int.tryParse(
          response.headers.get('content-length') ?? '',
        ),
        request: request,
      );
    } catch (_) {
      final cancelled = controller.signal.aborted;
      _abort(controller);
      if (cancelled) {
        throw http.RequestAbortedException(request.url);
      }
      throw http.ClientException(
        'The configured gateway could not be reached.',
      );
    }
  }

  Stream<List<int>> _readBody(
    web.ReadableStreamDefaultReader reader,
    web.AbortController controller,
  ) async* {
    var reachedEnd = false;
    try {
      while (true) {
        final chunk = await reader.read().toDart;
        if (chunk.done) {
          reachedEnd = true;
          break;
        }
        yield (chunk.value as JSUint8Array).toDart;
      }
    } finally {
      if (!reachedEnd) _abort(controller);
      _active.remove(controller);
      reader.releaseLock();
    }
  }

  void _abort(web.AbortController controller) {
    if (_active.remove(controller)) controller.abort();
  }

  @override
  void close() {
    _closed = true;
    for (final controller in _active.toList()) {
      _abort(controller);
    }
  }
}
