import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'provider/ai_provider.dart';

enum LocalModelConnectionStatus {
  reachable,
  invalidAddress,
  unavailable,
  timedOut,
  busy,
  authenticationRequired,
  listUnsupported,
  invalidResponse,
  cancelled,
}

class LocalModelConnectionResult {
  const LocalModelConnectionResult(this.status, [this.models = const []]);

  final LocalModelConnectionStatus status;
  final List<String> models;
}

const _maxModelListBytes = 64 * 1024;
const _maxListedModels = 64;

/// Checks discovery only. It sends no record, prompt or credential.
Future<LocalModelConnectionResult> checkLocalModelConnection(
  String baseUrl, {
  Future<void>? cancelled,
  http.Client Function() createClient = createAiProviderHttpClient,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final base = Uri.tryParse(baseUrl.trim());
  final completions = base == null ? null : _completions(base, 'models-check');
  if (base == null || completions == null) {
    return const LocalModelConnectionResult(
      LocalModelConnectionStatus.invalidAddress,
    );
  }
  final segments = completions.pathSegments;
  final endpoint = completions.replace(
    pathSegments: [...segments.take(segments.length - 2), 'models'],
  );
  final client = createClient();
  try {
    return await Future.any([
      _fetchModels(client, endpoint, base),
      if (cancelled != null)
        cancelled.then(
          (_) => const LocalModelConnectionResult(
            LocalModelConnectionStatus.cancelled,
          ),
        ),
    ]).timeout(timeout);
  } on TimeoutException {
    return const LocalModelConnectionResult(
      LocalModelConnectionStatus.timedOut,
    );
  } on http.ClientException {
    return const LocalModelConnectionResult(
      LocalModelConnectionStatus.unavailable,
    );
  } on FormatException {
    return const LocalModelConnectionResult(
      LocalModelConnectionStatus.invalidResponse,
    );
  } finally {
    client.close();
  }
}

Uri? _completions(Uri base, String model) => AiProviderConfig.loopback(
  baseUri: base,
  model: model,
  maxInputTokens: 1,
  maxOutputTokens: 1,
).completionsEndpoint;

Future<LocalModelConnectionResult> _fetchModels(
  http.Client client,
  Uri endpoint,
  Uri base,
) async {
  final request = http.Request('GET', endpoint)
    ..headers['Accept'] = 'application/json'
    ..followRedirects = false
    ..maxRedirects = 0;
  final response = await client.send(request);
  final status = switch (response.statusCode) {
    200 => LocalModelConnectionStatus.reachable,
    401 || 403 => LocalModelConnectionStatus.authenticationRequired,
    404 || 405 || 501 => LocalModelConnectionStatus.listUnsupported,
    429 || 503 => LocalModelConnectionStatus.busy,
    >= 300 && < 400 => LocalModelConnectionStatus.invalidResponse,
    _ => LocalModelConnectionStatus.unavailable,
  };
  if (status != LocalModelConnectionStatus.reachable) {
    return LocalModelConnectionResult(status);
  }
  if ((response.contentLength ?? 0) > _maxModelListBytes) {
    return const LocalModelConnectionResult(
      LocalModelConnectionStatus.invalidResponse,
    );
  }
  final body = <int>[];
  await for (final chunk in response.stream) {
    if (chunk.length > _maxModelListBytes - body.length) {
      return const LocalModelConnectionResult(
        LocalModelConnectionStatus.invalidResponse,
      );
    }
    body.addAll(chunk);
  }
  final json = jsonDecode(utf8.decode(body));
  if (json is! Map<String, dynamic> || json['data'] is! List) {
    return const LocalModelConnectionResult(
      LocalModelConnectionStatus.invalidResponse,
    );
  }
  final ids = <String>{};
  for (final row in json['data'] as List) {
    if (row is Map<String, dynamic> && row['id'] is String) {
      final id = row['id'] as String;
      if (_completions(base, id) != null) ids.add(id);
    }
    if (ids.length == _maxListedModels) break;
  }
  return LocalModelConnectionResult(status, List.unmodifiable(ids));
}
