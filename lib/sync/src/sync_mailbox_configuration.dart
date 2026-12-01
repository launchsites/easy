import 'dart:convert';

import 'paired_sync_transport.dart';

final _pathSegment = RegExp(r'^[A-Za-z0-9_~.-]{1,64}$');
final _tokenPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');

final class SyncMailboxConfiguration {
  SyncMailboxConfiguration._(this.endpoint, this.accessToken);

  factory SyncMailboxConfiguration({
    required String address,
    required String token,
  }) {
    final input = address.trim();
    final endpoint = input.length <= 500 ? Uri.tryParse(input) : null;
    if (endpoint == null ||
        endpoint.scheme != 'https' ||
        !endpoint.hasAuthority ||
        endpoint.host.isEmpty ||
        endpoint.authority.contains('@') ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        endpoint.port < 1 ||
        endpoint.port > 65535) {
      throw const FormatException('Enter the HTTPS address of your mailbox.');
    }
    final path = endpoint.pathSegments.toList();
    if (path.lastOrNull == '') path.removeLast();
    if (path.any(
      (segment) =>
          segment == '.' || segment == '..' || !_pathSegment.hasMatch(segment),
    )) {
      throw const FormatException('The mailbox address has an invalid path.');
    }
    final accessToken = token.trim();
    if (!_tokenPattern.hasMatch(accessToken) ||
        accessToken.length != 43 ||
        base64Url.encode(base64Url.decode('$accessToken=')) !=
            '$accessToken=') {
      throw const FormatException(
        'Enter the access token issued by your mailbox operator.',
      );
    }
    return SyncMailboxConfiguration._(
      endpoint.replace(pathSegments: path),
      accessToken,
    );
  }

  final Uri endpoint;
  final String accessToken;

  Uri slotUri(SyncExchangeSlot slot) => endpoint.replace(
    pathSegments: [
      ...endpoint.pathSegments,
      'v1',
      'mailbox',
      slot.incoming ? 'incoming' : 'outgoing',
      slot.kind.name,
    ],
  );
}
