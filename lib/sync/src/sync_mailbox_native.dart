import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'paired_sync_transport.dart';
import 'sync_journal_types.dart';
import 'sync_mailbox_configuration.dart';

const _contentType = 'application/octet-stream';
final _strongEtag = RegExp(r'^"[a-f0-9]{64}"$');
const _changed = SyncJournalException(
  'The mailbox changed during this transfer. Refresh and try again.',
);
const _invalidResponse = SyncJournalException(
  'The mailbox returned an invalid transfer response.',
);

PairedSyncTransport openSyncMailbox(
  SyncMailboxConfiguration configuration, {
  SecurityContext? securityContext,
  Duration timeout = const Duration(seconds: 12),
}) => _HttpsSyncMailbox(configuration, securityContext, timeout);

final class _HttpsSyncMailbox implements PairedSyncTransport {
  const _HttpsSyncMailbox(
    this._configuration,
    this._securityContext,
    this._timeout,
  );

  final SyncMailboxConfiguration _configuration;
  final SecurityContext? _securityContext;
  final Duration _timeout;

  @override
  Future<SyncExchangePacket?> read(SyncExchangeSlot slot) => _request((
    client,
  ) async {
    final request = await _open(client, 'GET', slot);
    final response = await request.close();
    if (response.statusCode == HttpStatus.notFound) return null;
    if (response.statusCode != HttpStatus.ok) {
      throw _responseFailure(response.statusCode);
    }
    final length = response.contentLength;
    final maximum = slot.kind.maximumBytes;
    final encoding = response.headers.value(HttpHeaders.contentEncodingHeader);
    if (length == 0 ||
        length > maximum ||
        encoding != null && encoding != 'identity') {
      throw _invalidResponse;
    }
    final version = _readEtag(response);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (chunk.length > maximum - bytes.length) throw _invalidResponse;
      bytes.add(chunk);
    }
    final packet = bytes.takeBytes();
    if (packet.isEmpty ||
        length >= 0 && packet.length != length ||
        _etag(packet) != version) {
      throw _invalidResponse;
    }
    return (bytes: packet, version: version);
  });

  @override
  Future<void> publish(
    SyncExchangeSlot slot,
    Uint8List bytes, {
    required String? priorVersion,
  }) async {
    if (slot.incoming ||
        bytes.isEmpty ||
        bytes.length > slot.kind.maximumBytes ||
        priorVersion != null && !_isEtag(priorVersion)) {
      throw const FormatException('Invalid mailbox publication.');
    }
    final version = _etag(bytes);
    var ambiguous = false;
    try {
      await _request((client) async {
        final request = await _open(client, 'PUT', slot);
        request.headers.set(HttpHeaders.contentTypeHeader, _contentType);
        request.headers.set(
          priorVersion == null
              ? HttpHeaders.ifNoneMatchHeader
              : HttpHeaders.ifMatchHeader,
          priorVersion ?? '*',
        );
        request.contentLength = bytes.length;
        request.add(bytes);
        ambiguous = true;
        final response = await request.close();
        if (response.statusCode == HttpStatus.preconditionFailed) {
          throw _changed;
        }
        if (response.statusCode != HttpStatus.noContent) {
          ambiguous = response.statusCode >= 500;
          throw _responseFailure(response.statusCode);
        }
        if (_readEtag(response) != version) throw _invalidResponse;
      });
    } on SyncJournalException {
      if (!ambiguous) rethrow;
      // A lost response may follow a committed PUT. A successful GET of the
      // exact bytes supplies evidence that it is safe to report completion.
      try {
        if ((await read(slot))?.version == version) return;
      } on SyncJournalException {
        // The journal and the last server state remain available for retry.
      }
      rethrow;
    }
  }

  Future<HttpClientRequest> _open(
    HttpClient client,
    String method,
    SyncExchangeSlot slot,
  ) async {
    final request = await client.openUrl(method, _configuration.slotUri(slot));
    request
      ..followRedirects = false
      ..persistentConnection = false;
    request.headers.set(
      HttpHeaders.authorizationHeader,
      'Bearer ${_configuration.accessToken}',
    );
    request.headers.set(HttpHeaders.acceptHeader, _contentType);
    return request;
  }

  Future<T> _request<T>(Future<T> Function(HttpClient) operation) async {
    final client = HttpClient(context: _securityContext)
      ..connectionTimeout = _timeout
      ..autoUncompress = false
      ..findProxy = (_) => 'DIRECT';
    try {
      return await operation(client).timeout(_timeout);
    } on TimeoutException {
      throw const SyncJournalException('The mailbox request timed out.');
    } on TlsException {
      throw const SyncJournalException(
        'The mailbox HTTPS certificate could not be verified.',
      );
    } on SocketException {
      throw const SyncJournalException('The mailbox could not be reached.');
    } on HttpException {
      throw const SyncJournalException(
        'The mailbox connection was interrupted.',
      );
    } finally {
      client.close(force: true);
    }
  }
}

String _etag(Uint8List bytes) => '"${sha256.convert(bytes)}"';
bool _isEtag(String value) => value.length == 66 && _strongEtag.hasMatch(value);

String _readEtag(HttpClientResponse response) {
  final values = response.headers[HttpHeaders.etagHeader];
  if (values == null || values.length != 1 || !_isEtag(values.single)) {
    throw _invalidResponse;
  }
  return values.single;
}

SyncJournalException _responseFailure(int status) =>
    SyncJournalException(switch (status) {
      301 ||
      302 ||
      303 ||
      307 ||
      308 => 'The mailbox redirected this request. Confirm its HTTPS address.',
      401 || 403 => 'The mailbox did not accept this access token.',
      429 => 'The mailbox is busy. Wait a moment and try again.',
      >= 500 => 'The mailbox is unavailable. Try again when it is back online.',
      _ => 'The mailbox could not complete this transfer.',
    });
