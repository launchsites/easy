import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../capture/capture_interpreter.dart';
import 'ai_budget.dart';
import 'ai_chat_message.dart';
import 'ai_enrichment.dart';
import 'ai_runtime_settings.dart';
import 'inference_jobs.dart';
import 'provider/ai_provider.dart';
import 'vision/meal_vision.dart';
import 'vision/vision_image.dart';

export 'ai_chat_message.dart';
export 'ai_runtime_settings.dart';
export 'ai_enrichment.dart' show AiEnrichmentCandidate, AiPendingEstimate;
export 'inference_jobs.dart' show AiCaptureRevision, AiRevisionLookup;
export 'provider/ai_provider.dart'
    show AiEstimateInput, canIncludeBreakdownNotes;
export 'vision/meal_vision.dart' show MealVisionReview, MealVisionTransmission;
export 'vision/vision_image.dart' show AiVisionImage;

class AiStoredState {
  const AiStoredState({required this.revision, required this.value});

  final int revision;
  final String value;
}

typedef AiRuntimeRead = Future<AiStoredState?> Function();
typedef AiRuntimeCompareAndSwap = Future<int?> Function(
  int expectedRevision,
  String value,
);
typedef AiAuthorize = Future<bool> Function(AiTransmissionPreview preview);
typedef AiAuthorizeAutomatic = Future<bool> Function(
  AiAutomaticPreview preview,
);
typedef _AiDurableState = ({
  AiRuntimeSettings settings,
  AiBudgetLedger ledger,
  AiEnrichmentState enrichment,
});

enum AiSettingsSaveStatus {
  saved,
  invalid,
  busy,
  storageUnavailable,
  vaultUnavailable,
  authorizationRequired,
}

enum AiRunStatus {
  ready,
  fallback,
  declined,
  stale,
  busy,
  blocked,
  storageUnavailable,
}

class AiTransmissionPreview {
  AiTransmissionPreview._({
    required this.route,
    required this.endpoint,
    required this.model,
    required Map<String, Object?> fields,
    required this.reserveMicros,
  }) : fields = Map.unmodifiable(fields);

  final AiRoute route;
  final Uri endpoint;
  final String model;
  final Map<String, Object?> fields;
  final int? reserveMicros;
}

class AiVoiceTranscriptionPreview {
  const AiVoiceTranscriptionPreview._({
    required this.endpoint,
    required this.model,
    required this.duration,
    required this.reserveMicros,
  });

  final Uri endpoint;
  final String model;
  final Duration duration;
  final int reserveMicros;
}

class AiAutomaticPreview {
  const AiAutomaticPreview._({
    required this.route,
    required this.endpoint,
    required this.model,
    required this.includeOptionalMetadata,
    required this.adaptiveEstimatePacing,
    required this.reserveMicros,
    required this.monthlyCapMicros,
  });

  final AiRoute route;
  final Uri endpoint;
  final String model;
  final bool includeOptionalMetadata;
  final bool adaptiveEstimatePacing;
  final int? reserveMicros;
  final int monthlyCapMicros;
}

class AiRuntimeOutcome<T> {
  const AiRuntimeOutcome._({
    required this.status,
    required this.source,
    this.value,
    this.message,
  });

  final AiRunStatus status;
  final AiRoute source;
  final T? value;
  final String? message;
}

class AiDurationReview {
  const AiDurationReview._({required this.duration, required this.uncertainty});

  final Duration duration;
  final String uncertainty;
  bool get requiresReview => true;
}

/// Opt-in review runtime. Its durable state contains settings and one GBP
/// ledger. Capture text and credentials stay outside that state.
class AiRuntime extends ChangeNotifier {
  AiRuntime({
    required this._read,
    required this._compareAndSwap,
    AiRuntimeHost host = AiRuntimeHost.native,
    bool? mediaAttachmentsAvailable,
    AiWritableCredentialVault? vault,
    http.Client? transport,
    DateTime Function()? clock,
    this._foreground = true,
  }) : host = kIsWeb ? AiRuntimeHost.browser : host,
       supportsMedia =
           mediaAttachmentsAvailable ??
           (!kIsWeb && host == AiRuntimeHost.native),
       _vault = kIsWeb || host == AiRuntimeHost.browser
           ? AiSessionCredentialVault()
           : vault ?? AiSessionCredentialVault(),
       _transport = transport ?? createAiProviderHttpClient(),
       _ownsTransport = transport == null,
       _clock = clock ?? DateTime.now;

  final AiRuntimeRead _read;
  final AiRuntimeCompareAndSwap _compareAndSwap;
  final AiRuntimeHost host;
  final bool supportsMedia;
  final AiWritableCredentialVault _vault;
  final http.Client _transport;
  final bool _ownsTransport;
  final DateTime Function() _clock;
  final String _requestNonce = base64Url.encode(
    List<int>.generate(12, (_) => _requestRandom.nextInt(256)),
  );
  AiRuntimeSettings _settings = const AiRuntimeSettings();
  AiEnrichmentState _enrichment = AiEnrichmentState();
  late AiBudgetLedger _ledger = _emptyLedger();
  late AiProviderClient _provider = _providerFor(_ledger);
  Future<void> _writes = Future.value();
  bool _foreground;
  bool _loaded = false;
  bool _storageReady = false;
  bool _busy = false;
  bool _savingSettings = false;
  bool _cancelOnBackground = false;
  bool _disposed = false;
  bool _cancelRequested = false;
  int _revision = 0;
  String? _durableValue;
  String? _browserCredentialReference;
  AiInferenceQueue? _queue;
  String? _runningId;
  int _serial = 0;

  AiRuntimeSettings get settings => _settings;
  AiBudgetReport get budget => _ledger.report();
  ({AiBudgetReport report, AiAutomaticPace? estimatePace}) get paidAllowance {
    final report = budget;
    return (
      report: report,
      estimatePace: _settings.route == AiRoute.api
          ? _automaticPace(paidBudget: report)
          : null,
    );
  }

  bool get busy => _busy;
  bool get storageReady => _storageReady;
  bool get persistentVault => _vault.persistent;
  bool get canRunMealVision =>
      supportsMedia &&
      _storageReady &&
      _settings.allowMealVision &&
      _settings.provider != null;
  bool get canTranscribeVoiceInCloud =>
      supportsMedia && _storageReady && _settings.cloudVoiceProvider != null;
  List<AiPendingEstimate> get pendingEstimates => _enrichment.pending;

  bool get automaticEstimateOpportunity {
    final pace = _automaticPace();
    return pace != null && _enrichment.permitsTime(_clock(), pace);
  }

  bool canAutomaticallyEstimate(AiEnrichmentCandidate candidate) {
    final pace = _automaticPace();
    return pace != null &&
        candidate.valid &&
        _enrichment.permits(
          candidate,
          _clock(),
          pace,
          allowLocalRetry: _settings.route == AiRoute.local,
        );
  }

  AiAutomaticPace? _automaticPace({AiBudgetReport? paidBudget}) {
    if (!_storageReady ||
        !_foreground ||
        !_settings.automaticEstimates ||
        (host == AiRuntimeHost.browser &&
            _browserCredentialReference == null) ||
        _enrichment.pending.length >= 32) {
      return null;
    }
    final adaptive = _settings.adaptiveEstimatePacing;
    return switch (_settings.route) {
      AiRoute.offline => null,
      AiRoute.local => AiAutomaticPace.forLocal(adaptive: adaptive),
      AiRoute.api => AiAutomaticPace.forApi(
        budget: paidBudget ?? budget,
        requestMicros: _maximumAutomaticQuote(_settings),
        adaptive: adaptive,
      ),
    };
  }

  int? _maximumAutomaticQuote(AiRuntimeSettings settings) {
    final quote = settings.provider?.budgetRequest(
      'automatic-estimate-preview',
      work: AiWorkKind.discretionary,
    );
    return quote == null ? null : _ledger.maximumCost(quote);
  }

  List<AiPendingEstimate> currentPendingEstimates(AiRevisionLookup current) =>
      List.unmodifiable(
        _enrichment.pending.where(
          (estimate) => estimate.isCurrent((id) => _lookup(current, id)),
        ),
      );

  Future<bool> load({bool refresh = false}) => _writeLane(() async {
    if (_disposed || (_busy && refresh)) return false;
    if (_loaded && !refresh) return _storageReady;
    try {
      final stored = await _read().timeout(const Duration(seconds: 5));
      final next = _decodeState(stored);
      _adoptState(next, stored);
      final ledger = next.ledger;
      final cutoff = _clock().subtract(_reservationRecoveryDelay);
      var hasUnresolved = false;
      for (final entry in ledger.reservations) {
        if (entry.state == AiReservationState.reserved &&
            !entry.reservedAt.isAfter(cutoff)) {
          ledger.abandon(
            entry.id,
            dispatched: entry.request.execution == AiExecution.paidApi,
          );
          hasUnresolved = true;
        }
      }
      if (hasUnresolved) await _commit(next.settings, ledger);
    } catch (_) {
      _storageReady = false;
    }
    _loaded = true;
    _notify();
    return _storageReady;
  });

  _AiDurableState _decodeState(AiStoredState? stored) {
    if (stored == null) {
      return (
        settings: const AiRuntimeSettings(),
        ledger: _emptyLedger(),
        enrichment: AiEnrichmentState(),
      );
    }
    if (stored.revision < 1) {
      throw const FormatException('Invalid state revision.');
    }
    final parsed = jsonDecode(stored.value) as Map<String, dynamic>;
    if (parsed['version'] is! int || parsed['version'] != 1) {
      throw const FormatException('Invalid AI state version.');
    }
    final settings = AiRuntimeSettings.fromJson(
      parsed['settings'] as Map<String, dynamic>,
    );
    final ledger = AiBudgetLedger.decode(
      jsonEncode(parsed['budget']),
      clock: _clock,
    );
    final enrichment = switch (parsed['enrichment']) {
      final Map<String, dynamic> data => AiEnrichmentState.fromJson(data),
      null => AiEnrichmentState(),
      _ => throw const FormatException('Invalid enrichment state.'),
    };
    if (!settings.valid ||
        !host.permits(settings) ||
        ledger.currency != 'GBP' ||
        ledger.monthlyCapMicros != settings.monthlyCapMicros) {
      throw const FormatException('Invalid AI state.');
    }
    return (settings: settings, ledger: ledger, enrichment: enrichment);
  }

  void _adoptState(_AiDurableState state, AiStoredState? stored) {
    _reconcileBrowserCredential(state.settings);
    _settings = state.settings;
    _ledger = state.ledger;
    _enrichment = state.enrichment;
    _provider = _providerFor(state.ledger);
    _revision = stored?.revision ?? 0;
    _durableValue = stored?.value;
    _storageReady = true;
  }

  Future<AiSettingsSaveStatus> saveSettings(
    AiRuntimeSettings next, {
    String? apiKey,
    AiAuthorizeAutomatic? authorizeAutomatic,
  }) async {
    await load();
    return _writeLane(() async {
      if (_busy) return AiSettingsSaveStatus.busy;
      _savingSettings = true;
      try {
        return await _saveAuthorizedSettings(next, apiKey, authorizeAutomatic);
      } finally {
        _savingSettings = false;
      }
    });
  }

  Future<AiSettingsSaveStatus> _saveAuthorizedSettings(
    AiRuntimeSettings next,
    String? apiKey,
    AiAuthorizeAutomatic? authorizeAutomatic,
  ) async {
    if (!_storageReady || _disposed) {
      return AiSettingsSaveStatus.storageUnavailable;
    }
    final reference = next.apiCredentialReference;
    if (!next.valid ||
        !host.permits(next) ||
        (!supportsMedia &&
            ((next.allowMealVision && !_settings.allowMealVision) ||
                (next.allowCloudTranscription &&
                    !_settings.allowCloudTranscription))) ||
        (host == AiRuntimeHost.browser &&
            apiKey != null &&
            next.route != AiRoute.api) ||
        (apiKey != null && (reference == null || !validAiKey(apiKey)))) {
      return AiSettingsSaveStatus.invalid;
    }
    if (_automaticNeedsConsent(_settings, next)) {
      final config = next.provider!;
      final callback = authorizeAutomatic;
      if (callback == null) return AiSettingsSaveStatus.authorizationRequired;
      if (!await _readHead()) return AiSettingsSaveStatus.storageUnavailable;
      if (next.route == AiRoute.api &&
          apiKey == null &&
          !await _keyAvailable(reference)) {
        return AiSettingsSaveStatus.vaultUnavailable;
      }
      final preview = AiAutomaticPreview._(
        route: next.route,
        endpoint: config.completionsEndpoint!,
        model: config.model,
        includeOptionalMetadata: next.includeOptionalMetadata,
        adaptiveEstimatePacing: next.adaptiveEstimatePacing,
        reserveMicros: next.route == AiRoute.api
            ? _ledger.maximumCost(
                config.budgetRequest('preview', work: AiWorkKind.discretionary),
              )
            : null,
        monthlyCapMicros: next.monthlyCapMicros,
      );
      if (next.route == AiRoute.api && preview.reserveMicros == null) {
        return AiSettingsSaveStatus.invalid;
      }
      try {
        if (!await callback(preview)) {
          return AiSettingsSaveStatus.authorizationRequired;
        }
      } catch (_) {
        return AiSettingsSaveStatus.authorizationRequired;
      }
      if (_disposed || !await _readHead()) {
        return AiSettingsSaveStatus.storageUnavailable;
      }
    }
    if (apiKey != null && host == AiRuntimeHost.native) {
      if (!await _readHead() || _disposed) {
        return AiSettingsSaveStatus.storageUnavailable;
      }
      if (_settings.route == AiRoute.api &&
          _settings.automaticEstimates &&
          _settings.apiCredentialReference == reference) {
        // An interrupted key replacement reopens with automatic work paused.
        final paused = AiRuntimeSettings.fromJson(
          _settings.toJson()
            ..['automaticEstimates'] = false
            ..['adaptiveEstimatePacing'] = false,
        );
        if (!await _commit(paused, _ledger) || _disposed) {
          return AiSettingsSaveStatus.storageUnavailable;
        }
        _settings = paused;
        _notify();
      }
      try {
        await _vault.write(reference!, apiKey);
      } catch (_) {
        return AiSettingsSaveStatus.vaultUnavailable;
      }
    }
    if (_disposed) return AiSettingsSaveStatus.storageUnavailable;
    final previousCap = _ledger.monthlyCapMicros;
    _ledger.setMonthlyCapMicros(next.monthlyCapMicros);
    if (!await _commit(next, _ledger)) {
      _ledger.setMonthlyCapMicros(previousCap);
      return AiSettingsSaveStatus.storageUnavailable;
    }
    if (host == AiRuntimeHost.browser && !_disposed) {
      _reconcileBrowserCredential(next);
      if (apiKey != null) {
        await _vault.write(reference!, apiKey);
        _browserCredentialReference = reference;
      }
    }
    _settings = next;
    _notify();
    return AiSettingsSaveStatus.saved;
  }

  Future<bool> hasApiKey() => _keyAvailable(_settings.apiCredentialReference);

  Future<bool> deleteApiKey() => _writeLane(() async {
    final reference = _settings.apiCredentialReference;
    if (_disposed || _busy || reference == null) return false;
    try {
      if (host == AiRuntimeHost.browser) {
        _clearBrowserCredential();
      } else {
        await _vault.delete(reference);
      }
      _notify();
      return true;
    } catch (_) {
      return false;
    }
  });

  void _reconcileBrowserCredential(AiRuntimeSettings settings) {
    if (host == AiRuntimeHost.browser &&
        _browserCredentialReference != null &&
        (settings.route != AiRoute.api ||
            _browserCredentialReference != settings.apiCredentialReference)) {
      _clearBrowserCredential();
    }
  }

  void _clearBrowserCredential() {
    (_vault as AiSessionCredentialVault).clear();
    _browserCredentialReference = null;
  }

  void setForeground(bool foreground) {
    _foreground = foreground;
    _queue?.setForeground(foreground);
    if (!foreground && _cancelOnBackground) cancelCurrent();
    if (!foreground && _busy && _queue == null) _cancelRequested = true;
  }

  void cancelCurrent() {
    if (!_busy) return;
    _cancelRequested = true;
    if (_runningId case final id?) _queue?.cancel(id);
  }

  Future<AiRuntimeOutcome<CaptureReview>> runCapture({
    required CaptureInput input,
    required AiRevisionLookup currentRevision,
    required AiAuthorize authorize,
  }) async {
    final manual = interpretCapture(input);
    final request = CaptureInput(
      id: _opaqueRequestId(),
      revision: 0,
      text: input.text,
      voiceTranscript: input.voiceTranscript,
      context: CaptureContext(
        anchor: input.context.anchor,
        timezone: input.context.timezone,
        focusCategory: input.context.focusCategory,
        categories: input.context.categories,
        categoryPaths: input.context.categoryPaths,
        records: input.context.records,
        selectedRecordId: input.context.selectedRecordId,
      ),
    );
    final live = _opaqueRevisionLookup(request.id, input, currentRevision);
    return _run(
      source: request,
      currentRevision: live,
      authorize: authorize,
      work: AiWorkKind.interactive,
      fallback: () => manual,
      payload: (settings) => aiCapturePayload(
        request,
        includeOptionalMetadata: settings.includeOptionalMetadata,
      ),
      routeBlock: (_) => captureEnrichmentChoices(input).isEmpty
          ? 'Review the captured items on this device.'
          : null,
      execute: (config, claim, settings, _) => _provider.capture(
        config: config,
        claim: claim,
        input: request,
        currentRevision: live,
        includeOptionalMetadata: settings.includeOptionalMetadata,
      ),
      convert: (review) => CaptureReview(
        input: input,
        proposals: review.proposals,
        issues: review.issues,
      ),
    );
  }

  /// Sends the recent conversation and any explicitly shared excerpt. The
  /// source supplies the revision fence and does not become provider input.
  Future<AiRuntimeOutcome<String>> runChat({
    required CaptureInput source,
    required List<AiChatMessage> messages,
    required AiRevisionLookup currentRevision,
    required AiAuthorize authorize,
    String? workspaceContext,
  }) async {
    if (messages.isEmpty ||
        messages.last.role != AiChatRole.user ||
        messages.last.text.trim().isEmpty) {
      return AiRuntimeOutcome._(
        status: AiRunStatus.blocked,
        source: settings.route,
        message: 'Enter a message to send.',
      );
    }
    final recent = List<AiChatMessage>.unmodifiable(
      messages.getRange(
        max(0, messages.length - maxAiChatHistoryMessages),
        messages.length,
      ),
    );
    final context = workspaceContext?.trim();
    final sharedContext = context == null || context.isEmpty ? null : context;
    late AiPreparedChat prepared;
    return _run(
      source: source,
      currentRevision: currentRevision,
      authorize: authorize,
      work: AiWorkKind.interactive,
      fallback: () => null,
      payload: (_) => {
        'action': 'chat',
        'includesWorkspaceContext': sharedContext != null,
      },
      routeBlock: (_) => null,
      fitsInteractive: (config) {
        final input = _provider.prepareChat(
          config,
          recent,
          workspaceContext: sharedContext,
        );
        if (input == null) return false;
        prepared = input;
        return true;
      },
      execute: (_, claim, _, _) => _provider.chat(
        input: prepared,
        claim: claim,
        currentRevision: currentRevision,
      ),
      convert: (reply) => reply,
      offlineMessage: 'Choose a local model or API in AI settings to chat.',
      failureMessage: 'The model did not return a chat reply. Try again.',
    );
  }

  Future<AiRuntimeOutcome<List<String>>> runTaskBreakdown({
    required CaptureInput source,
    String? reviewedNotes,
    required AiRevisionLookup currentRevision,
    required AiAuthorize authorize,
  }) {
    final input = AiTaskBreakdownInput(
      requestId: _opaqueRequestId(),
      title: source.text,
      reviewedNotes: reviewedNotes,
    );
    return _run(
      source: source,
      currentRevision: currentRevision,
      authorize: authorize,
      work: AiWorkKind.interactive,
      fallback: () => null,
      payload: (_) => input.fields,
      routeBlock: (_) => input.valid
          ? null
          : 'This task title or its notes exceed the supported limits.',
      fitsInteractive: (config) => _provider.fitsTaskBreakdown(config, input),
      requireReview: true,
      execute: (config, claim, _, _) => _provider.suggestTaskBreakdown(
        config: config,
        claim: claim,
        input: input,
        currentRevision: currentRevision,
      ),
      convert: (steps) => steps,
      failureMessage:
          'No AI steps were available. You can edit or add steps here.',
    );
  }

  Future<AiRuntimeOutcome<AiDurationReview>> runEstimate({
    required CaptureInput source,
    required AiEstimateInput input,
    required AiRevisionLookup currentRevision,
    required AiAuthorize authorize,
  }) {
    final request = CaptureInput(
      id: _opaqueRequestId(),
      revision: 0,
      text: source.text,
      context: CaptureContext(anchor: source.context.anchor),
    );
    final live = _opaqueRevisionLookup(request.id, source, currentRevision);

    return _run(
      source: request,
      currentRevision: live,
      authorize: authorize,
      work: AiWorkKind.discretionary,
      fallback: () => _offlineEstimate(input),
      payload: (settings) => aiEstimatePayload(
        _estimateInput(input, settings),
        captureId: request.id,
        sourceRevision: request.revision,
        contextRevision: request.context.revision,
      ),
      routeBlock: (_) => input.title.trim().isEmpty
          ? 'Enter a title to estimate its duration.'
          : null,
      execute: (config, claim, settings, includeRange) => _provider.estimate(
        config: config,
        claim: claim,
        input: _estimateInput(input, settings),
        currentRevision: live,
        includeRange: includeRange,
      ),
      convert: (estimate) => AiDurationReview._(
        duration: estimate.duration,
        uncertainty: estimate.details.reviewDescription,
      ),
    );
  }

  Future<AiRuntimeOutcome<MealVisionReview>> runMealVision({
    required CaptureInput source,
    required AiVisionImage image,
    required AiRevisionLookup currentRevision,
    required Future<bool> Function(MealVisionTransmission preview) authorize,
  }) async {
    if (!supportsMedia) {
      return AiRuntimeOutcome._(
        status: AiRunStatus.blocked,
        source: settings.route,
        message: 'This device cannot open saved photos for analysis.',
      );
    }
    final requestId = _opaqueRequestId();
    return _run(
      source: source,
      currentRevision: currentRevision,
      authorize: (preview) => authorize(
        MealVisionTransmission(
          image: image,
          endpoint: preview.endpoint,
          model: preview.model,
          reserveMicros: preview.reserveMicros,
        ),
      ),
      work: AiWorkKind.interactive,
      fallback: () => null,
      payload: (_) => {'requestId': requestId},
      routeBlock: (settings) => settings.allowMealVision
          ? null
          : 'Enable meal photo suggestions in AI settings.',
      execute: (config, claim, settings, _) => _provider.mealVision(
        config: config,
        claim: claim,
        requestId: requestId,
        image: image,
        imageInputTokenCeiling: _imageTokenCeiling(settings),
        currentRevision: currentRevision,
      ),
      convert: (review) => review,
      vision: (image: image, requestId: requestId),
    );
  }

  Future<AiRuntimeOutcome<String>> runVoiceTranscription({
    required CaptureInput source,
    required Uint8List wave,
    required AiRevisionLookup currentRevision,
    required Future<bool> Function(AiVoiceTranscriptionPreview) authorize,
  }) async {
    if (!supportsMedia) {
      return AiRuntimeOutcome._(
        status: AiRunStatus.blocked,
        source: settings.route,
        message: 'This device cannot open saved recordings for transcription.',
      );
    }
    final recording = AiVoiceRecording.tryRead(wave);
    if (recording == null) {
      return AiRuntimeOutcome._(
        status: AiRunStatus.blocked,
        source: settings.route,
        message: 'This recording is unavailable in the supported WAV format.',
      );
    }
    return _run(
      source: source,
      currentRevision: currentRevision,
      authorize: (preview) => authorize(
        AiVoiceTranscriptionPreview._(
          endpoint: preview.endpoint,
          model: preview.model,
          duration: recording.duration,
          reserveMicros: preview.reserveMicros!,
        ),
      ),
      work: AiWorkKind.interactive,
      fallback: () => null,
      payload: (_) => const {},
      routeBlock: (settings) => settings.cloudVoiceProvider == null
          ? 'Enable cloud transcription in AI settings.'
          : null,
      execute: (_, claim, settings, _) => _provider.transcribe(
        config: settings.cloudVoiceProvider!,
        claim: claim,
        recording: recording,
        currentRevision: currentRevision,
      ),
      convert: (text) => text,
      voice: recording,
    );
  }

  Future<AiRuntimeOutcome<AiPendingEstimate>> runAutomaticEstimate({
    required AiEnrichmentCandidate candidate,
    required AiRevisionLookup currentRevision,
  }) async {
    if (!candidate.valid ||
        _lookup(currentRevision, candidate.taskId) != candidate.revision) {
      return const AiRuntimeOutcome._(
        status: AiRunStatus.stale,
        source: AiRoute.offline,
      );
    }
    final anchor = _clock();
    final source = CaptureInput(
      id: _opaqueRequestId(),
      revision: 0,
      text: candidate.title,
      context: CaptureContext(anchor: anchor),
    );
    final input = AiEstimateInput(
      title: candidate.title,
      sampleDurationsMinutes: candidate.sampleDurationsMinutes,
      durationHistory: candidate.durationHistory,
    );
    AiCaptureRevision? live(String id) =>
        id == source.id &&
            _lookup(currentRevision, candidate.taskId) == candidate.revision
        ? (sourceRevision: 0, contextRevision: 0)
        : null;
    return _run(
      source: source,
      currentRevision: live,
      work: AiWorkKind.discretionary,
      automatic: candidate,
      fallback: () => null,
      payload: (settings) => aiEstimatePayload(
        _estimateInput(input, settings),
        captureId: source.id,
        sourceRevision: 0,
        contextRevision: 0,
      ),
      routeBlock: (_) => null,
      execute: (config, claim, settings, includeRange) => _provider.estimate(
        config: config,
        claim: claim,
        input: _estimateInput(input, settings),
        currentRevision: live,
        includeRange: includeRange,
      ),
      convert: (estimate) => AiPendingEstimate(
        taskId: candidate.taskId,
        sourceRevision: candidate.sourceRevision,
        contextRevision: candidate.contextRevision,
        durationMinutes: estimate.duration.inMinutes,
        route: settings.route,
        createdAt: _clock(),
        details: estimate.details,
      ),
      persistReview: (estimate) => _writeLane(() async {
        if (!_foreground || _cancelRequested || !_current(source, live)) {
          return false;
        }
        return _writeEnrichment(_enrichment.withEstimate(estimate));
      }),
    );
  }

  Future<bool> discardPendingEstimate(AiPendingEstimate estimate) =>
      _writeLane(() async {
        final next = _enrichment.withoutEstimate(estimate);
        if (next.pending.length == _enrichment.pending.length) return false;
        return _writeEnrichment(next);
      });

  Future<bool> discardObsoleteEstimates(AiRevisionLookup current) =>
      _writeLane(() async {
        if (_busy || !_storageReady) return false;
        final next = _enrichment.withoutObsoleteEstimates(
          (id) => _lookup(current, id),
        );
        if (identical(next, _enrichment)) return false;
        return _writeEnrichment(next);
      });

  Future<AiRuntimeOutcome<T>> _run<T extends Object, P extends Object>({
    required CaptureInput source,
    required AiRevisionLookup currentRevision,
    AiAuthorize? authorize,
    required AiWorkKind work,
    required T? Function() fallback,
    required Map<String, Object?> Function(AiRuntimeSettings settings) payload,
    required String? Function(AiRuntimeSettings settings) routeBlock,
    required Future<AiProviderResult<P>> Function(
      AiProviderConfig config,
      AiInferenceClaim claim,
      AiRuntimeSettings settings,
      bool includeEstimateRange,
    )
    execute,
    required T Function(P result) convert,
    AiEnrichmentCandidate? automatic,
    Future<bool> Function(T result)? persistReview,
    ({AiVisionImage image, String requestId})? vision,
    AiVoiceRecording? voice,
    bool Function(AiProviderConfig config)? fitsInteractive,
    bool requireReview = false,
    String? offlineMessage,
    String? failureMessage,
  }) async {
    final ready = await load();
    AiRuntimeOutcome<T> status(AiRunStatus state, [String? message]) =>
        AiRuntimeOutcome._(
          status: state,
          source: settings.route,
          message: message,
        );
    AiRuntimeOutcome<T> localReview([String? message]) {
      final value = fallback();
      return AiRuntimeOutcome._(
        status: value == null
            ? AiRunStatus.blocked
            : message == null
            ? AiRunStatus.ready
            : AiRunStatus.fallback,
        source: AiRoute.offline,
        value: value,
        message: message,
      );
    }

    if (!ready || _disposed) {
      return status(
        AiRunStatus.storageUnavailable,
        'Reload AI settings to continue.',
      );
    }
    if (_busy || _savingSettings) return status(AiRunStatus.busy);
    if (!_current(source, currentRevision)) return status(AiRunStatus.stale);
    final activeSettings = settings;
    if (!host.permits(activeSettings)) return status(AiRunStatus.blocked);
    final automaticLocal =
        automatic != null && activeSettings.route == AiRoute.local;
    final pace = automatic == null ? null : _automaticPace();
    if (automatic != null &&
        (pace == null ||
            !_enrichment.permits(
              automatic,
              _clock(),
              pace,
              allowLocalRetry: automaticLocal,
            ))) {
      return status(AiRunStatus.blocked);
    }
    final discretionary = work == AiWorkKind.discretionary;
    if (discretionary && !activeSettings.allowEstimates) {
      return status(AiRunStatus.blocked);
    }
    if (activeSettings.route == AiRoute.offline) {
      return localReview(offlineMessage);
    }
    if (!_foreground) return status(AiRunStatus.blocked);

    _busy = true;
    _cancelOnBackground =
        host == AiRuntimeHost.browser || automatic != null || voice != null;
    _cancelRequested = false;
    _notify();
    try {
      if (!await _verifyHead()) return status(AiRunStatus.storageUnavailable);
      if (!_current(source, currentRevision)) return status(AiRunStatus.stale);
      if (_cancelRequested || !_foreground) return status(AiRunStatus.declined);

      final configured = activeSettings.provider;
      final voiceConfig = voice == null
          ? null
          : activeSettings.cloudVoiceProvider;
      final endpoint = voiceConfig?.endpoint ?? configured?.completionsEndpoint;
      if (configured == null || endpoint == null) {
        return localReview('Configure a valid provider to use this route.');
      }
      if (routeBlock(activeSettings) case final message?) {
        return localReview(message);
      }
      final fields = payload(activeSettings);
      final compactEstimate =
          activeSettings.route == AiRoute.api &&
          automatic != null &&
          pace!.adaptive &&
          pace.dailyAttempts < 3;
      final config = compactEstimate
          ? _provider.compactPaidEstimateConfig(configured, fields)
          : configured;
      final wantsEstimateRange = switch (activeSettings.route) {
        AiRoute.offline => false,
        AiRoute.local => activeSettings.localEstimateRanges,
        AiRoute.api =>
          automatic == null || (pace!.adaptive && !compactEstimate),
      };
      final includeEstimateRange =
          discretionary &&
          wantsEstimateRange &&
          config.maxOutputTokens >= _minimumDetailedEstimateOutputTokens &&
          _provider.fitsRequest(
            config,
            fields,
            estimate: true,
            estimateRange: true,
          );
      final fits =
          voice != null ||
          (fitsInteractive?.call(config) ??
              (vision == null
                  ? includeEstimateRange ||
                        _provider.fitsRequest(
                          config,
                          fields,
                          estimate: discretionary,
                        )
                  : _provider.fitsMealVision(
                      config,
                      requestId: vision.requestId,
                      image: vision.image,
                      imageInputTokenCeiling: _imageTokenCeiling(
                        activeSettings,
                      ),
                    )));
      if (!fits) {
        return localReview('This input exceeds the configured request limit.');
      }
      final paid = config.execution == AiExecution.paidApi;
      final id = _requestId();
      final budgetRequest =
          voiceConfig?.budgetRequest(id) ??
          config.budgetRequest(id, work: work);
      final maximum = paid ? _ledger.maximumCost(budgetRequest) : null;
      if (paid) {
        final available = discretionary
            ? budget.discretionaryMicros
            : budget.remainingMicros;
        final forecastAtCap =
            automatic != null &&
            maximum != null &&
            maximum > 0 &&
            budget.projectedMicros >= budget.monthlyCapMicros;
        if (maximum == null || maximum > available || forecastAtCap) {
          return localReview(
            'The current allowance cannot cover this request.',
          );
        }
        if (!await _keyAvailable(config.credentialRef)) {
          return localReview(
            host == AiRuntimeHost.browser
                ? 'Add a session token for this gateway in AI settings.'
                : 'Add an API key for this endpoint in AI settings.',
          );
        }
      }
      if (!_current(source, currentRevision)) return status(AiRunStatus.stale);
      if (_cancelRequested || !_foreground) return status(AiRunStatus.declined);
      if (automatic == null &&
          (paid ||
              activeSettings.confirmLocal ||
              vision != null ||
              requireReview)) {
        var allowed = false;
        try {
          allowed =
              await authorize?.call(
                AiTransmissionPreview._(
                  route: activeSettings.route,
                  endpoint: endpoint,
                  model: voiceConfig?.model ?? config.model,
                  fields: fields,
                  reserveMicros: maximum,
                ),
              ) ??
              false;
        } catch (_) {
          return status(AiRunStatus.declined);
        }
        if (!allowed) return status(AiRunStatus.declined);
      }

      if (_cancelRequested || !_foreground) return status(AiRunStatus.declined);
      if (!await _verifyHead()) return status(AiRunStatus.storageUnavailable);
      if (!_current(source, currentRevision)) return status(AiRunStatus.stale);
      if (_cancelRequested || !_foreground) return status(AiRunStatus.declined);
      final queue = AiInferenceQueue(foreground: true, clock: _clock);
      _queue = queue;
      _runningId = id;
      queue.enqueue(
        AiInferenceRequest(
          id: id,
          captureId: source.id,
          sourceRevision: source.revision,
          contextRevision: source.context.revision,
          execution: config.execution,
          work: work,
        ),
      );
      final claim = queue.claimNext(
        currentRevision: (id) => _lookup(currentRevision, id),
        reservePaid: (_) => _ledger.reserve(budgetRequest).reservation,
      );
      if (claim == null) {
        return localReview('The current allowance cannot cover this request.');
      }
      var retryingLocal = false;
      if (automatic != null) {
        final remembered = await _writeLane(() async {
          final now = _clock();
          if (!_foreground ||
              _cancelRequested ||
              !_current(source, currentRevision) ||
              !_enrichment.permits(
                automatic,
                now,
                pace!,
                allowLocalRetry: automaticLocal,
              )) {
            return false;
          }
          retryingLocal = automaticLocal && _enrichment.hasAttempted(automatic);
          return _writeEnrichment(_enrichment.withAttempt(automatic, now));
        });
        if (!remembered) {
          queue.cancel(id);
          _ledger.abandon(id, dispatched: false);
          return status(
            _storageReady
                ? AiRunStatus.blocked
                : AiRunStatus.storageUnavailable,
          );
        }
        if (automaticLocal && !await _verifyHead()) {
          queue.cancel(id);
          return status(AiRunStatus.storageUnavailable);
        }
        if (!_foreground || _cancelRequested) {
          queue.cancel(id);
        } else if (!_current(source, currentRevision)) {
          queue.invalidateStale((id) => _lookup(currentRevision, id));
        }
      }

      final reply = await execute(
        config,
        claim,
        activeSettings,
        includeEstimateRange,
      );
      if (!identical(activeSettings, _settings) &&
          jsonEncode(activeSettings.toJson()) !=
              jsonEncode(_settings.toJson())) {
        queue.fail(
          claim,
          currentRevision: (id) => _lookup(currentRevision, id),
        );
        return status(AiRunStatus.stale);
      }
      if (reply.succeeded &&
          queue.complete(
            claim,
            currentRevision: (id) => _lookup(currentRevision, id),
            result: null,
          )) {
        final value = convert(reply.value!);
        if (persistReview != null && !await persistReview(value)) {
          return status(
            _storageReady ? AiRunStatus.stale : AiRunStatus.storageUnavailable,
          );
        }
        return AiRuntimeOutcome._(
          status: AiRunStatus.ready,
          source: activeSettings.route,
          value: value,
        );
      }
      queue.fail(claim, currentRevision: (id) => _lookup(currentRevision, id));
      if (reply.failure == AiProviderFailure.accountingUnavailable) {
        return status(AiRunStatus.storageUnavailable);
      }
      if (reply.failure == AiProviderFailure.stale ||
          !_current(source, currentRevision)) {
        return status(AiRunStatus.stale);
      }
      if (_cancelRequested || reply.failure == AiProviderFailure.cancelled) {
        return status(AiRunStatus.declined);
      }
      if (automatic != null &&
          automaticLocal &&
          !retryingLocal &&
          (reply.failure == AiProviderFailure.transportFailed ||
              (reply.failure == AiProviderFailure.providerRejected &&
                  reply.statusCode == 503))) {
        final remembered = await _writeLane(() async {
          if (!_foreground ||
              _cancelRequested ||
              !_current(source, currentRevision)) {
            return true;
          }
          return _writeEnrichment(
            _enrichment.withLocalRetry(
              automatic,
              _clock().add(_localEstimateRetryDelay),
            ),
          );
        });
        if (!remembered) return status(AiRunStatus.storageUnavailable);
      }
      return localReview(
        failureMessage ??
            (voice != null
                ? 'The provider could not transcribe this recording.'
                : vision == null
                ? 'Review this input using the offline tools.'
                : 'The provider could not review this photo.'),
      );
    } finally {
      _queue = null;
      _runningId = null;
      _busy = false;
      _cancelOnBackground = false;
      _notify();
    }
  }

  Future<bool> _verifyHead() => _writeLane(_readHead);

  Future<bool> _readHead() async {
    if (!_storageReady) return false;
    try {
      final recorded = await _read().timeout(const Duration(seconds: 5));
      if (recorded?.value != _durableValue ||
          (recorded?.revision ?? 0) != _revision) {
        _storageReady = false;
        _notify();
        return false;
      }
      return true;
    } catch (_) {
      _storageReady = false;
      _notify();
      return false;
    }
  }

  Future<bool> _commit(
    AiRuntimeSettings settings,
    AiBudgetLedger ledger, {
    AiEnrichmentState? enrichment,
  }) async {
    final data = _encodeState(settings, ledger, enrichment ?? _enrichment);
    if (data == _durableValue) return _readHead();
    try {
      final revision = await _compareAndSwap(_revision, data);
      if (revision == null || revision <= _revision) {
        _storageReady = false;
      } else {
        _revision = revision;
        _durableValue = data;
        return true;
      }
    } catch (_) {
      _storageReady = false;
    }
    _notify();
    return false;
  }

  String _encodeState(
    AiRuntimeSettings settings,
    AiBudgetLedger ledger,
    AiEnrichmentState enrichment,
  ) => jsonEncode({
    'version': 1,
    'settings': settings.toJson(),
    'budget': jsonDecode(ledger.encode()),
    'enrichment': enrichment.toJson(),
  });

  Future<bool> _reconcileProviderResolution(AiReservation resolution) async {
    if (resolution.state == AiReservationState.reserved) return false;
    try {
      for (var attempt = 0; attempt < 3; attempt++) {
        final stored = await _read().timeout(const Duration(seconds: 5));
        if (stored == null || stored.revision < _revision) return false;
        final next = _decodeState(stored);
        if (!next.ledger.reconcileResolution(resolution)) return false;
        final data = _encodeState(next.settings, next.ledger, next.enrichment);
        final revision = data == stored.value
            ? stored.revision
            : await _compareAndSwap(
                stored.revision,
                data,
              ).timeout(const Duration(seconds: 5));
        if (revision != null &&
            (revision > stored.revision || data == stored.value)) {
          _adoptState(next, AiStoredState(revision: revision, value: data));
          return true;
        }
      }
    } on Object {
      return false;
    }
    return false;
  }

  Future<bool> _writeEnrichment(AiEnrichmentState next) async {
    if (!_storageReady || _disposed) return false;
    if (!await _commit(_settings, _ledger, enrichment: next)) return false;
    _enrichment = next;
    _notify();
    return true;
  }

  Future<T> _writeLane<T>(Future<T> Function() action) {
    final operation = _writes.then((_) => action());
    _writes = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  AiBudgetLedger _emptyLedger() =>
      AiBudgetLedger(currency: 'GBP', monthlyCapMicros: 0, clock: _clock);

  String _requestId() {
    final stamp = _clock().microsecondsSinceEpoch;
    String id;
    do {
      id = '$stamp-ai-$_requestNonce-${_serial++}';
    } while (_ledger.reservation(id) != null);
    return id;
  }

  AiProviderClient _providerFor(AiBudgetLedger ledger) => AiProviderClient(
    transport: _transport,
    vault: _vault,
    ledger: ledger,
    persistBudget: (_) => _writeLane(() async {
      if (identical(ledger, _ledger)) {
        final id = _runningId;
        final resolution = id == null ? null : ledger.reservation(id);
        if (_storageReady &&
            await _commit(_settings, ledger) &&
            (resolution?.state != AiReservationState.reserved ||
                await _readHead())) {
          _notify();
          return;
        }
        if (resolution != null) {
          if (await _reconcileProviderResolution(resolution)) {
            _notify();
            return;
          }
        }
      }
      throw StateError('AI budget state unavailable.');
    }),
  );

  Future<bool> _keyAvailable(String? reference) async {
    if (reference == null) return false;
    try {
      final key = await _vault
          .read(reference)
          .timeout(const Duration(seconds: 5));
      return key != null && validAiKey(key);
    } catch (_) {
      return false;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    cancelCurrent();
    _disposed = true;
    if (host == AiRuntimeHost.browser) _clearBrowserCredential();
    if (_ownsTransport) _transport.close();
    super.dispose();
  }
}

const _reservationRecoveryDelay = Duration(minutes: 3);
const _localEstimateRetryDelay = Duration(minutes: 30);
final _requestRandom = Random.secure();

String _opaqueRequestId() => base64Url
    .encode(List<int>.generate(16, (_) => _requestRandom.nextInt(256)))
    .replaceAll('=', '');

AiRevisionLookup _opaqueRevisionLookup(
  String wireId,
  CaptureInput saved,
  AiRevisionLookup currentRevision,
) =>
    (id) =>
        id == wireId &&
            saved.revision >= 0 &&
            saved.context.revision >= 0 &&
            _current(saved, currentRevision)
        ? (sourceRevision: 0, contextRevision: 0)
        : null;

AiEstimateInput _estimateInput(
  AiEstimateInput input,
  AiRuntimeSettings settings,
) => AiEstimateInput(
  title: input.title,
  sampleDurationsMinutes: settings.includeOptionalMetadata
      ? _samples(input)
      : [],
  durationHistory: settings.includeOptionalMetadata
      ? input.durationHistory
      : null,
);

const _minimumDetailedEstimateOutputTokens = 128;

List<int> _samples(AiEstimateInput input) => [
  for (final value in input.sampleDurationsMinutes.take(32))
    if (value >= 1 && value <= 1440) value,
];

AiDurationReview? _offlineEstimate(AiEstimateInput input) {
  if (input.title.trim().isEmpty) return null;
  final samples = _samples(input)..sort();
  if (samples.isEmpty) return null;
  final mid = samples.length ~/ 2;
  final minutes = samples.length.isOdd
      ? samples[mid]
      : (samples[mid - 1] + samples[mid]) ~/ 2;
  return AiDurationReview._(
    duration: Duration(minutes: minutes),
    uncertainty: samples.length == 1
        ? 'One prior duration provides limited evidence.'
        : 'Median of ${samples.length} prior durations, ranging from '
              '${samples.first} to ${samples.last} minutes.',
  );
}

bool _current(CaptureInput input, AiRevisionLookup lookup) {
  return input.id.trim().isNotEmpty &&
      _lookup(lookup, input.id) ==
          (
            sourceRevision: input.revision,
            contextRevision: input.context.revision,
          );
}

int _imageTokenCeiling(AiRuntimeSettings settings) =>
    settings.route == AiRoute.api ? settings.imageInputTokenCeiling ?? 0 : 0;

bool _automaticNeedsConsent(AiRuntimeSettings before, AiRuntimeSettings after) {
  if (!after.automaticEstimates) return false;
  final prior = before.provider;
  final next = after.provider;
  return !before.automaticEstimates ||
      before.route != after.route ||
      prior?.completionsEndpoint != next?.completionsEndpoint ||
      prior?.model != next?.model ||
      prior?.tokenLimitField != next?.tokenLimitField ||
      (!before.includeOptionalMetadata && after.includeOptionalMetadata) ||
      (!before.adaptiveEstimatePacing && after.adaptiveEstimatePacing) ||
      after.monthlyCapMicros > before.monthlyCapMicros ||
      after.maxInputTokens > before.maxInputTokens ||
      after.maxOutputTokens > before.maxOutputTokens ||
      (after.inputMicrosPerMillion ?? 0) >
          (before.inputMicrosPerMillion ?? 0) ||
      (after.outputMicrosPerMillion ?? 0) >
          (before.outputMicrosPerMillion ?? 0);
}

AiCaptureRevision? _lookup(AiRevisionLookup lookup, String id) {
  try {
    return lookup(id);
  } catch (_) {
    return null;
  }
}
