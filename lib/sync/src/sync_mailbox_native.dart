import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'paired_sync_transport.dart';
import 'sync_journal_types.dart';
import 'sync_mailbox_configuration.dart';
import 'sync_mailbox_protocol.dart';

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
      throw mailboxStatusError(response.statusCode);
    }
    final length = response.contentLength;
    final maximum = slot.kind.maximumBytes;
    final encoding = response.headers.value(HttpHeaders.contentEncodingHeader);
    if (length == 0 ||
        length > maximum ||
        encoding != null && encoding != 'identity') {
      throw invalidMailboxResponse;
    }
    final version = _readEtag(response);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (chunk.length > maximum - bytes.length) throw invalidMailboxResponse;
      bytes.add(chunk);
    }
    final packet = bytes.takeBytes();
    if (packet.isEmpty ||
        length >= 0 && packet.length != length ||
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
      await _request((client) async {
        final request = await _open(client, 'PUT', slot);
        request.headers.set(HttpHeaders.contentTypeHeader, mailboxContentType);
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
          throw mailboxChanged;
        }
        if (response.statusCode != HttpStatus.noContent) {
          ambiguous = response.statusCode >= 500;
          throw mailboxStatusError(response.statusCode);
        }
        if (_readEtag(response) != version) throw invalidMailboxResponse;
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
    request.headers.set(HttpHeaders.acceptHeader, mailboxContentType);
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

String _readEtag(HttpClientResponse response) {
  final values = response.headers[HttpHeaders.etagHeader];
  if (values == null || values.length != 1 || !isMailboxEtag(values.single)) {
    throw invalidMailboxResponse;
  }
  return values.single;
}
