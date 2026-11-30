import 'dart:async';
import 'dart:convert';

import 'package:easy/ai/ai_runtime.dart';
import 'package:easy/ai/ai_settings_page.dart';
import 'package:easy/capture/capture_interpreter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test(
    'browser media availability gates jobs without erasing saved settings',
    () async {
      final account = _State();
      final active = account.open(media: true);
      final options = _gateway(photo: true, voice: true);
      expect(
        await active.saveSettings(options, apiKey: _token),
        AiSettingsSaveStatus.saved,
      );
      expect(active.canRunMealVision, isTrue);
      expect(active.canTranscribeVoiceInCloud, isTrue);

      final inactive = account.open();
      expect(await inactive.load(), isTrue);
      expect(inactive.settings.route, AiRoute.api);
      expect(inactive.settings.allowMealVision, isTrue);
      expect(inactive.settings.allowCloudTranscription, isTrue);
      expect(inactive.canRunMealVision, isFalse);
      expect(inactive.canTranscribeVoiceInCloud, isFalse);
      expect(await inactive.hasApiKey(), isFalse);
      expect(account.posts, 0);
    },
  );

  test(
    'two approved browser tabs cannot spend the same one-call allowance',
    () async {
      final account = _State();
      final first = account.open();
      final second = account.open();
      final settings = _gateway(cap: 8704);
      for (final runtime in [first, second]) {
        expect(
          await runtime.saveSettings(settings, apiKey: _token),
          AiSettingsSaveStatus.saved,
        );
      }
      final ready = Completer<void>();
      final release = Completer<bool>();
      var approvals = 0;
      Future<AiRuntimeOutcome<CaptureReview>> attempt(AiRuntime runtime) =>
          runtime.runCapture(
            input: _input(),
            currentRevision: (_) => (sourceRevision: 1, contextRevision: 2),
            authorize: (_) {
              if (++approvals == 2) ready.complete();
              return release.future;
            },
          );
      final outcomes = Future.wait([attempt(first), attempt(second)]);
      await ready.future.timeout(const Duration(seconds: 2));
      release.complete(true);
      await outcomes;
      expect(account.posts, 1);
      final reopened = account.open();
      expect(await reopened.load(), isTrue);
      expect(reopened.budget.chargedMicros, 8704);
      expect(reopened.budget.remainingMicros, 0);
    },
  );

  test(
    'browser token lasts for the tab while its GBP ledger survives',
    () async {
      final account = _State();
      final runtime = account.open();
      expect(await runtime.load(), isTrue);
      expect(runtime.settings.route, AiRoute.offline);
      expect(runtime.settings.apiBaseUrl, isEmpty);
      expect(runtime.persistentVault, isFalse);
      expect(
        await runtime.saveSettings(
          _gateway(automatic: true),
          apiKey: _token,
          authorizeAutomatic: (preview) async {
            expect(preview.endpoint.host, 'my-gateway.test');
            expect(preview.includeOptionalMetadata, isFalse);
            return true;
          },
        ),
        AiSettingsSaveStatus.saved,
      );
      expect(await runtime.hasApiKey(), isTrue);
      expect(runtime.automaticEstimateOpportunity, isTrue);
      expect(account.vaultReads, 0);
      expect(account.vaultWrites, 0);
      expect(account.stored!.value, isNot(contains(_token)));
      final source = _input();
      final first = await runtime.runCapture(
        input: source,
        currentRevision: (_) => (sourceRevision: 1, contextRevision: 2),
        authorize: (preview) async {
          expect(preview.endpoint.path, '/v1/chat/completions');
          expect(preview.fields['timezone'], isNull);
          return true;
        },
      );
      expect(first.status, AiRunStatus.fallback);
      expect(account.posts, 1);
      final spent = runtime.budget.chargedMicros;
      expect(spent, greaterThan(0));

      final reopened = account.open();
      expect(await reopened.load(), isTrue);
      expect(reopened.settings.route, AiRoute.api);
      expect(reopened.budget.chargedMicros, spent);
      expect(await reopened.hasApiKey(), isFalse);
      expect(reopened.automaticEstimateOpportunity, isFalse);
      expect(
        (await reopened.runCapture(
          input: source,
          currentRevision: (_) => (sourceRevision: 1, contextRevision: 2),
          authorize: (_) async => fail('Credentials are needed before review.'),
        )).message,
        contains('session token'),
      );
      expect(account.posts, 1);
    },
  );

  test(
    'browser policy rejects media and loopback even if submitted directly',
    () async {
      final account = _State();
      final runtime = account.open();
      for (final settings in [
        const AiRuntimeSettings(route: AiRoute.local, localModel: 'loopback'),
        _gateway(photo: true),
        _gateway(voice: true),
        _gateway(url: 'http://insecure-gateway.test/v1'),
      ]) {
        expect(
          await runtime.saveSettings(settings, apiKey: _token),
          AiSettingsSaveStatus.invalid,
        );
      }
      expect(runtime.canRunMealVision, isFalse);
      expect(runtime.canTranscribeVoiceInCloud, isFalse);
      expect(account.stored, isNull);
      expect(account.vaultWrites, 0);
      expect(account.posts, 0);
    },
  );

  test('changing or disabling the browser gateway clears its token', () async {
    final account = _State();
    final runtime = account.open();
    expect(
      await runtime.saveSettings(_gateway(), apiKey: _token),
      AiSettingsSaveStatus.saved,
    );
    expect(await runtime.hasApiKey(), isTrue);
    expect(
      await runtime.saveSettings(_gateway(url: 'https://new-gateway.test/v1')),
      AiSettingsSaveStatus.saved,
    );
    expect(await runtime.hasApiKey(), isFalse);
    expect(await runtime.saveSettings(_gateway()), AiSettingsSaveStatus.saved);
    expect(await runtime.hasApiKey(), isFalse);
    expect(
      await runtime.saveSettings(_gateway(), apiKey: _token),
      AiSettingsSaveStatus.saved,
    );
    expect(
      await runtime.saveSettings(const AiRuntimeSettings()),
      AiSettingsSaveStatus.saved,
    );
    expect(await runtime.saveSettings(_gateway()), AiSettingsSaveStatus.saved);
    expect(await runtime.hasApiKey(), isFalse);
    expect(account.vaultWrites, 0);
    expect(account.posts, 0);
  });

  testWidgets('browser settings expose an empty gateway and session token', (
    tester,
  ) async {
    final runtime = _State().open();
    await tester.pumpWidget(
      MaterialApp(home: AiSettingsPage(runtime: runtime)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Local'), findsNothing);
    await tester.tap(find.text('API'));
    await tester.pumpAndSettle();
    expect(find.text('HTTPS gateway'), findsOneWidget);
    expect(find.text('Gateway base URL'), findsOneWidget);
    expect(find.text('Session token'), findsOneWidget);
    final choices = tester.widgetList<TextField>(find.byType(TextField));
    final url = choices.singleWhere(
      (field) => field.decoration?.labelText == 'Gateway base URL',
    );
    final token = choices.singleWhere(
      (field) => field.decoration?.labelText == 'Session token',
    );
    expect(url.controller!.text, isEmpty);
    expect(url.decoration!.hintText, isNull);
    expect(token.controller!.text, isEmpty);
    expect(token.obscureText, isTrue);
    expect(token.autofillHints, isNull);
    expect(token.keyboardType, TextInputType.visiblePassword);
    await tester.enterText(find.byWidget(token), _token);
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('Meal photo suggestions'), findsNothing);
    expect(find.text('Cloud transcription'), findsNothing);
    expect(find.text('Suggest durations'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(token.controller!.text, isEmpty);
  });
}

const _token = 'fixture-browser-session-token';

AiRuntimeSettings _gateway({
  String url = 'https://my-gateway.test/v1',
  int cap = 40000000,
  bool automatic = false,
  bool photo = false,
  bool voice = false,
}) => AiRuntimeSettings(
  route: AiRoute.api,
  apiBaseUrl: url,
  apiModel: 'fixture-text',
  monthlyCapMicros: cap,
  inputMicrosPerMillion: 1000000,
  outputMicrosPerMillion: 1000000,
  allowEstimates: true,
  automaticEstimates: automatic,
  allowMealVision: photo,
  imageInputTokenCeiling: photo ? 1024 : null,
  allowCloudTranscription: voice,
  cloudTranscriptionModel: voice ? 'speech-model' : '',
  cloudTranscriptionMaxMicros: voice ? 1000 : null,
);

CaptureInput _input() => CaptureInput(
  id: 'synthetic-browser-capture',
  text: 'Send the project outline',
  revision: 1,
  context: CaptureContext(
    anchor: DateTime.utc(2026, 11, 15),
    revision: 2,
    timezone: 'Europe/London',
  ),
);

class _State {
  AiStoredState? stored;
  int vaultReads = 0;
  int vaultWrites = 0;
  int posts = 0;

  AiRuntime open({bool media = false}) {
    final runtime = AiRuntime(
      host: AiRuntimeHost.browser,
      mediaAttachmentsAvailable: media,
      read: () async => stored,
      compareAndSwap: (expected, value) async {
        if ((stored?.revision ?? 0) != expected) return null;
        stored = AiStoredState(revision: expected + 1, value: value);
        return stored!.revision;
      },
      clock: () => DateTime.utc(2026, 11, 15),
      vault: AiCallbackCredentialVault(
        readSecret: (_) async {
          vaultReads++;
          return 'synthetic-persistent-vault-token';
        },
        writeSecret: (_, _) async => vaultWrites++,
        deleteSecret: (_) async =>
            fail('Browser must not use a persistent vault.'),
      ),
      transport: MockClient((request) async {
        posts++;
        expect(request.headers['authorization'], 'Bearer $_token');
        expect(request.followRedirects, isFalse);
        expect(jsonDecode(stored!.value).toString(), isNot(contains(_token)));
        return http.Response('{}', 200);
      }),
    );
    addTearDown(runtime.dispose);
    return runtime;
  }
}
