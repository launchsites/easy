import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:easy/sync/manual_sync_workspace.dart';
import 'package:easy/sync/src/paired_sync_exchange.dart';
import 'package:easy/sync/src/paired_sync_transport.dart';
import 'package:easy/sync/src/sync_mailbox_native.dart';
import 'package:easy/sync/sync_mailbox_exchange.dart';
import 'package:flutter_test/flutter_test.dart';

const _note = (kind: SyncRecordKind.note, id: 'shared-note');
const _outbox = (kind: SyncExchangePacketKind.bundle, incoming: false);
const _inbox = (kind: SyncExchangePacketKind.bundle, incoming: true);
const _progress = (kind: SyncExchangePacketKind.progress, incoming: false);
final _senderToken = _token(10);
final _recipientToken = _token(20);

String _token(int fill) =>
    base64Url.encode(List.filled(32, fill)).replaceAll('=', '');

void main() {
  late Directory temporary;
  late _TlsFiles tls;
  late bool opensslAvailable;

  setUpAll(() async {
    temporary = await Directory.systemTemp.createTemp('easy-mailbox-tls-');
    try {
      opensslAvailable =
          (await Process.run('openssl', ['version'])).exitCode == 0;
    } on ProcessException {
      opensslAvailable = false;
    }
    if (opensslAvailable) tls = await _TlsFiles.generate(temporary);
  });
  tearDownAll(() => temporary.delete(recursive: true));

  Future<_Relay?> relay() async {
    if (!opensslAvailable) {
      markTestSkipped('OpenSSL supplies disposable loopback TLS certificates.');
      return null;
    }
    final relay = await _Relay.open(tls.serverContext);
    addTearDown(relay.close);
    return relay;
  }

  test(
    'configuration requires a scoped token and an explicit HTTPS origin',
    () {
      final valid = SyncMailboxConfiguration(
        address: ' https://mail.example.org:8443/sync/ ',
        token: _senderToken,
      );
      expect(
        valid.slotUri(_inbox).toString(),
        'https://mail.example.org:8443/sync/v1/mailbox/incoming/bundle',
      );
      for (final address in [
        'http://mail.example.org',
        'https://someone@mail.example.org',
        'https://mail.example.org?token=other',
        'https://mail.example.org/#later',
        'https://mail.example.org/local/%2Fnext',
        'https:///missing-host',
      ]) {
        expect(
          () => SyncMailboxConfiguration(address: address, token: _senderToken),
          throwsFormatException,
        );
      }
      expect(
        () => SyncMailboxConfiguration(
          address: 'https://mail.example.org',
          token: 'bad token',
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'HTTPS publication and receipt interruption preserve reviewed pages',
    () async {
      final server = await relay();
      if (server == null) return;
      final sourceCredentials = SyncDeviceCredentials(_MemoryVault());
      final destinationCredentials = SyncDeviceCredentials(_MemoryVault());
      final sourcePath = temporary.uri.resolve('source.sqlite3').toFilePath();
      final destinationPath = temporary.uri
          .resolve('destination.sqlite3')
          .toFilePath();
      final source = await ManualSyncWorkspace.create(
        credentials: sourceCredentials,
        databasePath: sourcePath,
      );
      addTearDown(source.close);
      var destination = await ManualSyncWorkspace.create(
        credentials: destinationCredentials,
        databasePath: destinationPath,
        workspaceId: source.workspaceId,
      );
      addTearDown(() => destination.close());
      await _pair(source, destination);

      PairedSyncExchange sender() => PairedSyncExchange(
        workspace: source,
        peerId: destination.device.fingerprint,
        transport: server.transport(_senderToken, tls.clientContext),
      );
      PairedSyncExchange recipient() => PairedSyncExchange(
        workspace: destination,
        peerId: source.device.fingerprint,
        transport: server.transport(_recipientToken, tls.clientContext),
      );
      await source.writeLocalChange(
        record: _note,
        kind: SyncChangeKind.patch,
        fields: {'body': 'First local note'},
      );
      expect(server.requests, isEmpty);
      server.fault = _RelayFault.dropAfterPut;
      final sent = (await sender().send())!;
      expect(sent.retryOfPending, isFalse);
      expect(server.publications, 1);
      expect(server.slots.values.single.bytes, sent.bytes);
      expect(
        String.fromCharCodes(sent.bytes),
        isNot(contains('First local note')),
      );

      await source.writeLocalChange(
        record: _note,
        kind: SyncChangeKind.patch,
        fields: {'body': 'Second local edit'},
      );
      final retry = (await sender().send())!;
      expect(retry.bytes, sent.bytes);
      expect(retry.retryOfPending, isTrue);
      expect(retry.hasMore, isTrue);
      expect(server.publications, 1);

      final reviewed = (await recipient().reviewIncoming())!;
      expect(await destination.readRecord(_note), isNull);
      final committed = await destination.commitIncoming(reviewed);
      server.fault = _RelayFault.dropBeforePut;
      await expectLater(
        recipient().acknowledge(reviewed, committed),
        throwsA(isA<SyncJournalException>()),
      );
      expect(server.publications, 1);
      expect((await sender().send())?.bytes, sent.bytes);

      await destination.close();
      destination = await ManualSyncWorkspace.open(
        credentials: destinationCredentials,
        databasePath: destinationPath,
        workspaceId: source.workspaceId,
      );
      final replayed = (await recipient().reviewIncoming())!;
      expect(replayed.duplicateCount, 1);
      final duplicate = await destination.commitIncoming(replayed);
      expect(duplicate.revision, committed.revision);
      server.fault = _RelayFault.dropAfterPut;
      await recipient().acknowledge(replayed, duplicate);
      expect(server.publications, 2);
      expect(server.slots[(false, 'progress')]?.bytes, isNotEmpty);

      final next = (await sender().send())!;
      expect(next.retryOfPending, isFalse);
      expect(next.bytes, isNot(sent.bytes));
      final edited = (await recipient().reviewIncoming())!;
      final updated = await destination.commitIncoming(edited);
      await recipient().acknowledge(edited, updated);
      expect(await sender().send(), isNull);
      expect(
        (await destination.readRecord(_note))?.fields['body']?.single.value,
        'Second local edit',
      );
      expect(source.workspaceId, destination.workspaceId);
      expect(server.slots.length, 2);

      final revoke = await source.reviewRevocation(
        destination.device.fingerprint,
      );
      await source.confirmRevocation(revoke);
      final before = server.requests.length;
      await expectLater(sender().send(), throwsA(isA<SyncTrustException>()));
      expect(server.requests.length, before);
    },
  );

  test(
    'HTTPS routes are authenticated, versioned, bounded and never redirected',
    () async {
      final server = await relay();
      if (server == null) return;
      final left = server.transport(_senderToken, tls.clientContext);
      final right = server.transport(_recipientToken, tls.clientContext);
      final unauthenticated = server.transport(_token(42), tls.clientContext);
      await expectLater(
        unauthenticated.read(_outbox),
        throwsA(
          isA<SyncJournalException>().having(
            (error) => error.message,
            'message',
            contains('access token'),
          ),
        ),
      );
      final beforeUntrusted = server.requests.length;
      await expectLater(
        server.transport(_senderToken, null).read(_outbox),
        throwsA(
          isA<SyncJournalException>().having(
            (error) => error.message,
            'message',
            contains('certificate'),
          ),
        ),
      );
      expect(server.requests.length, beforeUntrusted);

      await left.publish(_outbox, Uint8List.fromList([1]), priorVersion: null);
      final saved = (await right.read(_inbox))!;
      expect(saved.bytes, [1]);
      expect(await right.read(_outbox), isNull);
      await expectLater(
        unauthenticated.publish(
          _outbox,
          Uint8List.fromList([42]),
          priorVersion: saved.version,
        ),
        throwsA(
          isA<SyncJournalException>().having(
            (error) => error.message,
            'message',
            contains('access token'),
          ),
        ),
      );
      expect((await left.read(_outbox))?.bytes, saved.bytes);
      expect(server.publications, 1);

      Future<bool> replace(int value) async {
        try {
          await left.publish(
            _outbox,
            Uint8List.fromList([value]),
            priorVersion: saved.version,
          );
          return true;
        } on SyncJournalException {
          return false;
        }
      }

      final applied = await Future.wait([replace(2), replace(3)]);
      expect(applied.where((value) => value), hasLength(1));
      final current = (await left.read(_outbox))!;
      await left.publish(_outbox, current.bytes, priorVersion: saved.version);
      expect(server.publications, 2);

      final requests = server.requests.length;
      await expectLater(
        right.publish(
          _inbox,
          Uint8List.fromList([4]),
          priorVersion: current.version,
        ),
        throwsFormatException,
      );
      await expectLater(
        right.publish(
          _progress,
          Uint8List(_progress.kind.maximumBytes + 1),
          priorVersion: null,
        ),
        throwsFormatException,
      );
      expect(server.requests.length, requests);

      server.fault = _RelayFault.redirect;
      await expectLater(
        left.read(_outbox),
        throwsA(
          isA<SyncJournalException>().having(
            (error) => error.message,
            'message',
            contains('redirected'),
          ),
        ),
      );
      expect(server.requests.skip(requests), ['/v1/mailbox/outgoing/bundle']);

      server.fault = _RelayFault.overlongStream;
      await expectLater(
        left.read(_progress),
        throwsA(isA<SyncJournalException>()),
      );
      server.fault = _RelayFault.invalidEtag;
      await expectLater(
        right.read(_inbox),
        throwsA(isA<SyncJournalException>()),
      );
      expect((await right.read(_inbox))?.bytes, current.bytes);
    },
  );

  test('the deployable companion reopens its mailbox over real TLS', () async {
    if (!opensslAvailable || !await _hasCompanionRuntime()) {
      markTestSkipped('OpenSSL and Uvicorn enable the companion smoke.');
      return;
    }
    final database = temporary.uri.resolve('companion.sqlite3').toFilePath();
    final cli = [
      File('service/sync_mailbox/easy_mailbox.py').absolute.path,
      '--database',
      database,
    ];
    expect((await Process.run('python3', [...cli, 'init'])).exitCode, 0);
    final pairing = await Process.run('python3', [...cli, 'pair']);
    expect(pairing.exitCode, 0);
    final tokens = const LineSplitter()
        .convert(pairing.stdout as String)
        .skip(1)
        .map((line) => line.split(': ').last)
        .toList();
    expect(tokens.length, 2);
    Future<_Companion> launch() async {
      final service = await _Companion.start(cli, tls);
      addTearDown(service.close);
      return service;
    }

    final first = await launch();
    final sender = first.transport(tokens.first, tls.clientContext);
    final recipient = first.transport(tokens.last, tls.clientContext);
    final sample = Uint8List.fromList([9, 5, 3, 2]);
    await sender.publish(_outbox, sample, priorVersion: null);
    final saved = (await recipient.read(_inbox))!;
    expect(saved.bytes, sample);
    await first.close();

    final reopened = await launch();
    final read = reopened.transport(tokens.last, tls.clientContext);
    expect((await read.read(_inbox))?.version, saved.version);
    expect((await read.read(_inbox))?.bytes, sample);
    await read.publish(
      _progress,
      Uint8List.fromList([1, 3, 7]),
      priorVersion: null,
    );
    final resumed = reopened.transport(tokens.first, tls.clientContext);
    expect(
      (await resumed.read((
        kind: SyncExchangePacketKind.progress,
        incoming: true,
      )))?.bytes,
      [1, 3, 7],
    );
  });
}

Future<bool> _hasCompanionRuntime() async {
  try {
    return (await Process.run('python3', ['-c', 'import uvicorn'])).exitCode ==
        0;
  } on ProcessException {
    return false;
  }
}

final class _Companion {
  _Companion(this._process, this._logs, this._port);

  final Process _process;
  final StreamSubscription<String> _logs;
  final int _port;
  bool _closed = false;

  static Future<_Companion> start(List<String> cli, _TlsFiles tls) async {
    final process = await Process.start('python3', [
      ...cli,
      'serve',
      '--port',
      '0',
      '--tls-cert',
      tls.certificate,
      '--tls-key',
      tls.privateKey,
    ]);
    unawaited(process.stdout.drain<void>());
    final ready = Completer<int>();
    final port = RegExp(r'https://127\.0\.0\.1:(\d+)');
    final logs = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (port.firstMatch(line) case final address?
              when !ready.isCompleted) {
            ready.complete(int.parse(address.group(1)!));
          }
        });
    unawaited(
      process.exitCode.then((_) {
        if (!ready.isCompleted) {
          ready.completeError(StateError('The test mailbox did not start.'));
        }
      }),
    );
    try {
      return _Companion(
        process,
        logs,
        await ready.future.timeout(const Duration(seconds: 10)),
      );
    } catch (_) {
      process.kill();
      await logs.cancel();
      rethrow;
    }
  }

  PairedSyncTransport transport(String token, SecurityContext context) =>
      openSyncMailbox(
        SyncMailboxConfiguration(
          address: 'https://127.0.0.1:$_port',
          token: token,
        ),
        securityContext: context,
      );

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _process.kill(ProcessSignal.sigterm);
    try {
      await _process.exitCode.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      _process.kill(ProcessSignal.sigkill);
      await _process.exitCode;
    } finally {
      await _logs.cancel();
    }
  }
}

Future<void> _pair(
  ManualSyncWorkspace first,
  ManualSyncWorkspace second,
) async {
  final invitation = await first.createInvitation();
  final response = await second.respond(invitation.code);
  final review = await invitation.receiveResponse(response.code);
  final firstApproval = await review.confirmComparison(
    response.review.comparisonCode,
  );
  final secondApproval = await response.review.confirmComparison(
    review.comparisonCode,
  );
  final left = await review.finish(secondApproval);
  final right = await response.review.finish(firstApproval);
  try {
    await first.approvePair(left, expectedRevision: 0);
    await second.approvePair(right, expectedRevision: 0);
  } finally {
    left.discard();
    right.discard();
  }
}

final class _MemoryVault implements SyncSecretVault {
  final _secrets = <String, String>{};

  @override
  Future<String?> read(String reference) async => _secrets[reference];

  @override
  Future<void> write(String reference, String secret) async {
    _secrets[reference] = secret;
  }

  @override
  Future<void> delete(String reference) async {
    _secrets.remove(reference);
  }
}

final class _TlsFiles {
  const _TlsFiles(this.certificate, this.privateKey);

  final String certificate;
  final String privateKey;

  static Future<_TlsFiles> generate(Directory directory) async {
    final certificate = directory.uri.resolve('loopback.pem').toFilePath();
    final privateKey = directory.uri.resolve('loopback.key').toFilePath();
    final settings = await File.fromUri(directory.uri.resolve('openssl.cnf'))
        .writeAsString('''
[req]
prompt = no
distinguished_name = identity
x509_extensions = extensions

[identity]
CN = Easy Sync Mailbox Test

[extensions]
subjectAltName = IP:127.0.0.1
basicConstraints = critical, CA:TRUE
keyUsage = critical, digitalSignature, keyEncipherment, keyCertSign
''');
    final generated = await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '1',
      '-config',
      settings.path,
      '-keyout',
      privateKey,
      '-out',
      certificate,
    ]);
    if (generated.exitCode != 0) {
      throw StateError('Could not create a disposable TLS certificate.');
    }
    return _TlsFiles(certificate, privateKey);
  }

  SecurityContext get serverContext => SecurityContext()
    ..useCertificateChain(certificate)
    ..usePrivateKey(privateKey);

  SecurityContext get clientContext =>
      SecurityContext(withTrustedRoots: false)
        ..setTrustedCertificates(certificate);
}

enum _RelayFault {
  dropBeforePut,
  dropAfterPut,
  redirect,
  overlongStream,
  invalidEtag,
}

final class _Relay {
  _Relay._(this._server);

  final HttpServer _server;
  final requests = <String>[];
  final slots = <(bool, String), SyncExchangePacket>{};
  _RelayFault? fault;
  int publications = 0;

  static Future<_Relay> open(SecurityContext context) async {
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    final relay = _Relay._(server);
    server.listen((request) => unawaited(relay._handle(request)));
    return relay;
  }

  Future<void> close() => _server.close(force: true);

  PairedSyncTransport transport(String token, SecurityContext? context) =>
      openSyncMailbox(
        SyncMailboxConfiguration(
          address: 'https://127.0.0.1:${_server.port}',
          token: token,
        ),
        securityContext: context,
        timeout: const Duration(seconds: 3),
      );

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    requests.add(request.uri.path);
    final token = request.headers.value(HttpHeaders.authorizationHeader);
    final fromLeft = switch (token) {
      final value? when value == 'Bearer $_senderToken' => true,
      final value? when value == 'Bearer $_recipientToken' => false,
      _ => null,
    };
    if (fromLeft == null) {
      response.statusCode = HttpStatus.unauthorized;
      await response.close();
      return;
    }
    final parameters = request.uri.pathSegments;
    if (parameters.length != 4 ||
        parameters[0] != 'v1' ||
        parameters[1] != 'mailbox' ||
        !const {'incoming', 'outgoing'}.contains(parameters[2]) ||
        !const {'bundle', 'progress'}.contains(parameters[3])) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    final incoming = parameters[2] == 'incoming';
    final key = (fromLeft != incoming, parameters[3]);
    final action = switch ((request.method, fault)) {
      (
        'GET',
        _RelayFault.redirect ||
            _RelayFault.overlongStream ||
            _RelayFault.invalidEtag,
      ) =>
        fault,
      ('PUT', _RelayFault.dropBeforePut || _RelayFault.dropAfterPut) => fault,
      _ => null,
    };
    if (action != null) fault = null;
    if (request.method == 'GET') {
      if (action == _RelayFault.redirect) {
        response
          ..statusCode = HttpStatus.temporaryRedirect
          ..headers.set(HttpHeaders.locationHeader, '/unexpected-target');
      } else if (action == _RelayFault.overlongStream) {
        response.headers.set(HttpHeaders.etagHeader, '"${'1' * 64}"');
        response.add(
          Uint8List(SyncExchangePacketKind.progress.maximumBytes + 1),
        );
      } else if (slots[key] case final current?) {
        response.headers.set(
          HttpHeaders.etagHeader,
          action == _RelayFault.invalidEtag
              ? '"${'2' * 64}"'
              : current.version!,
        );
        response.add(current.bytes);
      } else {
        response.statusCode = HttpStatus.notFound;
      }
    } else if (request.method == 'PUT' && !incoming) {
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in request) {
        bytes.add(chunk);
      }
      if (action == _RelayFault.dropBeforePut) {
        (await response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      final current = slots[key];
      final matches = current == null
          ? request.headers.value(HttpHeaders.ifNoneMatchHeader) == '*'
          : request.headers.value(HttpHeaders.ifMatchHeader) == current.version;
      if (!matches) {
        response.statusCode = HttpStatus.preconditionFailed;
      } else {
        final packet = bytes.takeBytes();
        final etag = '"${sha256.convert(packet)}"';
        slots[key] = (bytes: packet, version: etag);
        publications++;
        if (action == _RelayFault.dropAfterPut) {
          (await response.detachSocket(writeHeaders: false)).destroy();
          return;
        }
        response
          ..statusCode = HttpStatus.noContent
          ..headers.set(HttpHeaders.etagHeader, etag);
      }
    } else {
      response.statusCode = HttpStatus.forbidden;
    }
    await response.close();
  }
}
