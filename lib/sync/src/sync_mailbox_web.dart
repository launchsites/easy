import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'paired_sync_transport.dart';
import 'sync_journal_types.dart';
import 'sync_mailbox_configuration.dart';
import 'sync_mailbox_protocol.dart';

PairedSyncTransport openSyncMailbox(
  SyncMailboxConfiguration configuration, {
  Duration timeout = const Duration(seconds: 12),
}) => _BrowserSyncMailbox(configuration, timeout);

final class _BrowserSyncMailbox implements PairedSyncTransport {
  const _BrowserSyncMailbox(this._configuration, this._timeout);

  final SyncMailboxConfiguration _configuration;
  final Duration _timeout;

  @override
  Future<SyncExchangePacket?> read(SyncExchangeSlot slot) =>
      _request((controller) async {
        final response = await _open(controller, 'GET', slot);
        if (response.status == 404) return null;
        if (response.status != 200) throw mailboxStatusError(response.status);

        final maximum = slot.kind.maximumBytes;
        final advertised = response.headers.get('content-length');
        final length = advertised == null ? null : int.tryParse(advertised);
        final encoding = response.headers.get('content-encoding');
        if ((advertised != null && length == null) ||
            (length != null && (length < 1 || length > maximum)) ||
            (encoding != null && encoding != 'identity')) {
          throw invalidMailboxResponse;
        }
        final version = _readVersion(response);
        final body = response.body;
        if (body == null) throw invalidMailboxResponse;
        final reader = body.getReader() as web.ReadableStreamDefaultReader;
        final bytes = BytesBuilder(copy: false);
        try {
          while (true) {
            final item = await reader.read().toDart;
            if (item.done) break;
            final raw = item.value;
            if (raw == null || !raw.isA<JSUint8Array>()) {
              throw invalidMailboxResponse;
            }
            final chunk = (raw as JSUint8Array).toDart;
            if (chunk.length > maximum - bytes.length) {
              throw invalidMailboxResponse;
            }
            bytes.add(chunk);
          }
        } finally {
          reader.releaseLock();
        }
        final packet = bytes.takeBytes();
        if (packet.isEmpty ||
            (length != null && packet.length != length) ||
            mailboxEtag(packet) != version) {
          throw invalidMailboxResponse;
        }
        return (bytes: packet, version: version);
      });

  @override
  Future<void> publish(
    SyncExchangeSlot slot,
    Uint8List bytes, {
    required String? priorVersion,
  }) async {
    validateMailboxWrite(slot, bytes, priorVersion);
    final version = mailboxEtag(bytes);
    var ambiguous = false;
    try {
      await _request((controller) async {
        ambiguous = true;
        final response = await _open(
          controller,
          'PUT',
          slot,
          body: bytes,
          priorVersion: priorVersion,
        );
        if (response.status == 412) throw mailboxChanged;
        if (response.status != 204) {
          ambiguous = response.status >= 500;
          throw mailboxStatusError(response.status);
        }
        if (_readVersion(response) != version) throw invalidMailboxResponse;
      });
    } on SyncJournalException {
      if (!ambiguous) rethrow;
      try {
        if ((await read(slot))?.version == version) return;
      } on SyncJournalException {
        // The explicit retry can reopen the last stored bundle.
      }
      rethrow;
    }
  }

  Future<web.Response> _open(
    web.AbortController controller,
    String method,
    SyncExchangeSlot slot, {
    Uint8List? body,
    String? priorVersion,
  }) {
    final headers = web.Headers()
      ..set('Authorization', 'Bearer ${_configuration.accessToken}')
      ..set('Accept', mailboxContentType);
    if (body != null) {
      headers
        ..set('Content-Type', mailboxContentType)
        ..set(
          priorVersion == null ? 'If-None-Match' : 'If-Match',
          priorVersion ?? '*',
        );
    }
    return web.window
        .fetch(
          _configuration.slotUri(slot).toString().toJS,
          web.RequestInit(
            method: method,
            headers: headers,
            body: body?.toJS,
            mode: 'cors',
            credentials: 'omit',
            redirect: 'error',
            cache: 'no-store',
            referrerPolicy: 'no-referrer',
            keepalive: false,
            signal: controller.signal,
          ),
        )
        .toDart;
  }

  Future<T> _request<T>(
    Future<T> Function(web.AbortController) operation,
  ) async {
    if (!web.window.isSecureContext ||
        web.window.location.protocol != 'https:') {
      throw const SyncJournalException(
        'Open Easy from a secure browser address to use a mailbox.',
      );
    }
    final controller = web.AbortController();
    try {
      return await operation(controller).timeout(_timeout);
    } on TimeoutException {
      throw const SyncJournalException('The mailbox request timed out.');
    } on SyncJournalException {
      rethrow;
    } catch (_) {
      throw const SyncJournalException(
        'The mailbox could not be reached. Check its HTTPS address and allowed browser origins.',
      );
    } finally {
      controller.abort();
    }
  }
}

String _readVersion(web.Response response) {
  final value = response.headers.get('etag');
  if (value == null) {
    throw const SyncJournalException(
      'The mailbox response is missing a readable ETag.',
    );
  }
  if (!isMailboxEtag(value)) throw invalidMailboxResponse;
  return value;
}
