import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../ui_theme.dart';
import 'ai_runtime.dart';
import 'local_model_connection_check.dart';

Future<bool> showAiTransmissionDialog(
  BuildContext context,
  AiTransmissionPreview preview,
) async {
  final paid = preview.route == AiRoute.api;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(paid ? 'Send to API?' : 'Send to local runtime?'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(preview.endpoint.toString()),
              const SizedBox(height: 4),
              Text(preview.model, style: const TextStyle(color: muted)),
              if (preview.reserveMicros case final reserve?) ...[
                const SizedBox(height: 9),
                Text('Reserve ${formatPoundsMicros(reserve)}'),
              ],
              const SizedBox(height: 16),
              const Text('Fields sent', style: sectionHeadingStyle),
              const SizedBox(height: 8),
              SelectableText(
                const JsonEncoder.withIndent('  ').convert(preview.fields),
                style: const TextStyle(fontSize: 13),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send'),
            ),
          ],
        ),
      ) ??
      false;
}

Future<bool> showAiAutomaticDialog(
  BuildContext context,
  AiAutomaticPreview preview,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Enable automatic estimates?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(preview.endpoint.toString()),
            Text(preview.model, style: const TextStyle(color: muted)),
            const SizedBox(height: 12),
            Text(
              preview.adaptiveEstimatePacing
                  ? preview.route == AiRoute.api
                        ? 'Up to 12 estimates a day as your forecast allows. '
                              'Tighter budgets use smaller requests for point estimates.'
                        : 'At least 20 minutes between estimates, up to six a day while Easy is active.'
                  : 'Up to one request in each clock hour while Easy is active.',
            ),
            const Text('Fields sent', style: sectionHeadingStyle),
            const Text('Task title and temporary request ID'),
            if (preview.includeOptionalMetadata)
              const Text('Prior durations and grouped timing ranges'),
            if (preview.reserveMicros case final reserve?) ...[
              const SizedBox(height: 10),
              Text('Reserve up to ${formatPoundsMicros(reserve)} per request'),
              Text(
                'Monthly limit ${formatPoundsMicros(preview.monthlyCapMicros)}',
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Enable'),
          ),
        ],
      ),
    ) ??
    false;

Future<bool> showAiCloudTranscriptionDialog(
  BuildContext context,
  AiVoiceTranscriptionPreview preview,
) async {
  final elapsed = preview.duration;
  final seconds = elapsed.inMilliseconds / 1000;
  final duration = seconds < 1
      ? 'Under 1 second'
      : '${elapsed.inMinutes}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}';
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Send this recording?'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('One saved voice recording'),
              Text(duration, style: const TextStyle(color: muted)),
              const SizedBox(height: 12),
              SelectableText(preview.endpoint.toString()),
              Text(preview.model, style: const TextStyle(color: muted)),
              const SizedBox(height: 12),
              Text(
                'Count ${formatPoundsMicros(preview.reserveMicros)} '
                'against this device’s AI allowance.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send recording'),
            ),
          ],
        ),
      ) ??
      false;
}

class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({required this.runtime, super.key});

  final AiRuntime runtime;

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  final _apiUrl = TextEditingController();
  final _apiModel = TextEditingController();
  final _apiKey = TextEditingController();
  final _localUrl = TextEditingController();
  final _localModel = TextEditingController();
  final _cap = TextEditingController();
  final _inputRate = TextEditingController();
  final _outputRate = TextEditingController();
  final _inputTokens = TextEditingController();
  final _outputTokens = TextEditingController();
  final _imageTokens = TextEditingController();
  final _voiceModel = TextEditingController();
  final _voiceCost = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  bool _hasKey = false;
  AiRoute _route = AiRoute.offline;
  bool _metadata = false;
  bool _confirmLocal = true;
  bool _localCaptureJsonSchema = false;
  bool _localEstimateRanges = false;
  bool _estimates = false;
  bool _automatic = false;
  bool _adaptive = false;
  bool _mealVision = false;
  bool _cloudTranscription = false;
  bool _completionTokens = true;
  String? _error;

  AiRuntime get _runtime => widget.runtime;

  @override
  void initState() {
    super.initState();
    _runtime.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    _runtime.removeListener(_changed);
    _apiKey.clear();
    for (final field in [
      _apiUrl,
      _apiModel,
      _apiKey,
      _localUrl,
      _localModel,
      _cap,
      _inputRate,
      _outputRate,
      _inputTokens,
      _outputTokens,
      _imageTokens,
      _voiceModel,
      _voiceCost,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load({bool refresh = false}) async {
    final ok = await _runtime.load(refresh: refresh);
    final key = ok && await _runtime.hasApiKey();
    if (!mounted) return;
    final settings = _runtime.settings;
    setState(() {
      _loading = false;
      _route = settings.route;
      _metadata = settings.includeOptionalMetadata;
      _confirmLocal = settings.confirmLocal;
      _localCaptureJsonSchema = settings.localCaptureJsonSchema;
      _localEstimateRanges = settings.localEstimateRanges;
      _estimates = settings.allowEstimates;
      _automatic = settings.automaticEstimates;
      _adaptive = settings.adaptiveEstimatePacing;
      _mealVision = settings.allowMealVision;
      _cloudTranscription = settings.allowCloudTranscription;
      _completionTokens = settings.apiUsesCompletionTokenLimit;
      _apiUrl.text = settings.apiBaseUrl;
      _apiModel.text = settings.apiModel;
      _localUrl.text = settings.localBaseUrl;
      _localModel.text = settings.localModel;
      _cap.text = _poundsValue(settings.monthlyCapMicros);
      _inputRate.text = _poundsValue(settings.inputMicrosPerMillion);
      _outputRate.text = _poundsValue(settings.outputMicrosPerMillion);
      _inputTokens.text = '${settings.maxInputTokens}';
      _outputTokens.text = '${settings.maxOutputTokens}';
      _imageTokens.text = settings.imageInputTokenCeiling?.toString() ?? '';
      _voiceModel.text = settings.cloudTranscriptionModel;
      _voiceCost.text = _poundsValue(settings.cloudTranscriptionMaxMicros);
      _hasKey = key;
    });
  }

  String _poundsValue(int? micros) =>
      micros == null ? '' : formatPoundsMicros(micros).substring(1);

  void _selectRoute(AiRoute route) {
    setState(() {
      if (route != AiRoute.api) _apiKey.clear();
      if (route == AiRoute.offline) {
        _automatic = false;
        _mealVision = false;
      }
      _route = route;
      _error = null;
    });
  }

  void _resetLocalEstimateRanges() {
    if (_localEstimateRanges) setState(() => _localEstimateRanges = false);
  }

  Future<void> _save() async {
    if (_saving) return;
    final prior = _runtime.settings;
    final paid = _route == AiRoute.api;
    final local = _route == AiRoute.local;
    final media = _runtime.supportsMedia;
    final browser = _runtime.host == AiRuntimeHost.browser;
    final cap = parsePoundsMicros(_cap.text);
    final inputRate = paid
        ? parsePoundsMicros(_inputRate.text)
        : prior.inputMicrosPerMillion;
    final outputRate = paid
        ? parsePoundsMicros(_outputRate.text)
        : prior.outputMicrosPerMillion;
    final inputTokens = _route == AiRoute.offline
        ? prior.maxInputTokens
        : int.tryParse(_inputTokens.text.trim());
    final outputTokens = _route == AiRoute.offline
        ? prior.maxOutputTokens
        : int.tryParse(_outputTokens.text.trim());
    if (cap == null || (paid && (inputRate == null || outputRate == null))) {
      setState(
        () => _error = 'Enter valid pound amounts for the limit and rates.',
      );
      return;
    }
    if (inputTokens == null ||
        outputTokens == null ||
        inputTokens < 1 ||
        outputTokens < 1) {
      setState(() => _error = 'Enter positive token limits.');
      return;
    }
    final imageCeiling = paid && media && _mealVision
        ? int.tryParse(_imageTokens.text.trim())
        : prior.imageInputTokenCeiling;
    if (paid &&
        media &&
        _mealVision &&
        (imageCeiling == null ||
            imageCeiling < 1 ||
            imageCeiling >= inputTokens)) {
      setState(
        () => _error = 'Enter an image token limit below the input limit.',
      );
      return;
    }
    final cloudVoice =
        paid && (media ? _cloudTranscription : prior.allowCloudTranscription);
    final voiceCost = cloudVoice && media
        ? parsePoundsMicros(_voiceCost.text)
        : prior.cloudTranscriptionMaxMicros;
    if (cloudVoice &&
        media &&
        (_voiceModel.text.trim().isEmpty ||
            voiceCost == null ||
            voiceCost <= 0)) {
      setState(() => _error = 'Enter a transcription model and cost ceiling.');
      return;
    }
    final next = AiRuntimeSettings(
      route: _route,
      apiBaseUrl: paid ? _apiUrl.text.trim() : prior.apiBaseUrl,
      apiModel: paid ? _apiModel.text.trim() : prior.apiModel,
      localBaseUrl: local ? _localUrl.text.trim() : prior.localBaseUrl,
      localModel: local ? _localModel.text.trim() : prior.localModel,
      localCaptureJsonSchema: local
          ? _localCaptureJsonSchema
          : prior.localCaptureJsonSchema,
      localEstimateRanges: local
          ? _localEstimateRanges
          : prior.localEstimateRanges,
      monthlyCapMicros: cap,
      inputMicrosPerMillion: inputRate,
      outputMicrosPerMillion: outputRate,
      maxInputTokens: inputTokens,
      maxOutputTokens: outputTokens,
      includeOptionalMetadata: _metadata,
      confirmLocal: _confirmLocal,
      allowEstimates: _estimates,
      automaticEstimates: _automatic,
      adaptiveEstimatePacing: _automatic && _adaptive,
      allowMealVision: media ? _mealVision : paid && prior.allowMealVision,
      imageInputTokenCeiling: imageCeiling,
      allowCloudTranscription: cloudVoice,
      cloudTranscriptionModel: paid
          ? _voiceModel.text.trim()
          : prior.cloudTranscriptionModel,
      cloudTranscriptionMaxMicros: voiceCost,
      apiUsesCompletionTokenLimit: _completionTokens,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    final key = paid && _apiKey.text.isNotEmpty ? _apiKey.text : null;
    _apiKey.clear();
    final status = await _runtime.saveSettings(
      next,
      apiKey: key,
      authorizeAutomatic: (preview) async =>
          mounted && await showAiAutomaticDialog(context, preview),
    );
    if (!mounted) return;
    final hasKey = await _runtime.hasApiKey();
    if (!mounted) return;
    setState(() {
      _saving = false;
      _hasKey = hasKey;
      _error = switch (status) {
        AiSettingsSaveStatus.saved => null,
        AiSettingsSaveStatus.invalid =>
          'Check the endpoint, model, and request limits.',
        AiSettingsSaveStatus.busy => 'Finish the current review before saving.',
        AiSettingsSaveStatus.storageUnavailable =>
          'Reload AI settings before saving.',
        AiSettingsSaveStatus.vaultUnavailable =>
          browser
              ? 'Add a session token for this gateway.'
              : 'The selected vault could not save this key.',
        AiSettingsSaveStatus.authorizationRequired =>
          'Review the automatic estimate details to enable it.',
      };
    });
    if (status == AiSettingsSaveStatus.saved) {
      FocusScope.of(context).unfocus();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('AI settings saved')));
    }
  }

  Future<void> _deleteKey() async {
    final browser = _runtime.host == AiRuntimeHost.browser;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(browser ? 'Remove session token?' : 'Remove API key?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final removed = await _runtime.deleteApiKey();
    if (!mounted) return;
    setState(() {
      if (removed) _hasKey = false;
      _error = removed
          ? null
          : browser
          ? 'The token could not be removed.'
          : 'The key could not be removed.';
    });
  }

  Widget _money(TextEditingController field, String label) => TextField(
    controller: field,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(labelText: label, prefixText: '£ '),
  );

  Widget _usage() {
    final (report: budget, :estimatePace) = _runtime.paidAllowance;
    if (budget.monthlyCapMicros == 0 &&
        budget.committedMicros == 0 &&
        _runtime.settings.route != AiRoute.api) {
      return const SizedBox.shrink();
    }
    final month = MaterialLocalizations.of(context)
        .formatMonthYear(DateTime(budget.month.year, budget.month.month));
    final automatic =
        _runtime.settings.route == AiRoute.api &&
        _runtime.settings.automaticEstimates;
    final automaticSummary = !_hasKey
        ? _runtime.host == AiRuntimeHost.browser
              ? 'Automatic estimates need a session token.'
              : 'Automatic estimates need an API key.'
        : estimatePace == null
        ? 'Automatic estimates are paused.'
        : estimatePace.adaptive
        ? 'Up to ${estimatePace.dailyAttempts} automatic '
              '${estimatePace.dailyAttempts == 1 ? 'estimate' : 'estimates'} '
              'a day at the current forecast. '
              'At least ${estimatePace.minimumMinutes} minutes apart.'
        : 'Up to one automatic estimate in each clock hour.';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: raisedPaper,
          border: Border.all(color: line),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(month, style: sectionHeadingStyle),
                  Text(
                    'Saved limit ${formatPoundsMicros(budget.monthlyCapMicros)}',
                    style: const TextStyle(color: muted),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 20,
                runSpacing: 12,
                children: [
                  _usageValue('Charged', budget.chargedMicros),
                  _usageValue('Available', budget.remainingMicros),
                  _usageValue('Month-end forecast', budget.projectedMicros),
                  if (budget.reservedMicros > 0)
                    _usageValue('Held', budget.reservedMicros),
                ],
              ),
              if (budget.reservedMicros > 0)
                _usageDetail(
                  'Held amounts count against the limit while requests are in progress.',
                ),
              if (budget.fixedPriceCalls > 0)
                _usageDetail(
                  'Fixed-price requests counted at their configured amount · ${formatPoundsMicros(budget.fixedPriceMicros)}',
                ),
              if (budget.missingUsageCalls > 0)
                _usageDetail(
                  'Full holds counted for ${budget.missingUsageCalls} '
                  '${budget.missingUsageCalls == 1 ? 'request' : 'requests'} without reported usage.',
                ),
              if (budget.providerOverageCalls > 0)
                _usageDetail(
                  'Provider-reported usage exceeded the amount held for at least one request.',
                ),
              if (automatic) _usageDetail(automaticSummary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _usageDetail(String text) => Padding(
    padding: const EdgeInsets.only(top: 9),
    child: Text(text, style: const TextStyle(color: muted)),
  );

  Widget _usageValue(String title, int amount) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(title, style: const TextStyle(color: muted)),
      Text(
        formatPoundsMicros(amount),
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ],
  );

  Widget _settingsContent() {
    final api = _route == AiRoute.api;
    final local = _route == AiRoute.local;
    final browser = _runtime.host == AiRuntimeHost.browser;
    final media = _runtime.supportsMedia;
    final existingKey =
        _hasKey && _apiUrl.text.trim() == _runtime.settings.apiBaseUrl;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 26),
      children: [
        Wrap(
          spacing: 7,
          runSpacing: 5,
          children: [
            for (final (route, label) in [
              (AiRoute.offline, 'Offline'),
              if (_runtime.host.supportsLocal) (AiRoute.local, 'Local'),
              (AiRoute.api, 'API'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _route == route,
                showCheckmark: false,
                onSelected: (_) => _selectRoute(route),
              ),
          ],
        ),
        const SizedBox(height: 18),
        _usage(),
        _money(_cap, 'Monthly API limit'),
        if (api || local) ...[
          const SizedBox(height: 20),
          Text(
            api
                ? browser
                      ? 'HTTPS gateway'
                      : 'API provider'
                : 'Loopback runtime',
            style: sectionHeadingStyle,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: api ? _apiUrl : _localUrl,
            keyboardType: TextInputType.url,
            autocorrect: false,
            onChanged: api
                ? (_) => setState(() {})
                : (_) => _resetLocalEstimateRanges(),
            decoration: InputDecoration(
              labelText: browser ? 'Gateway base URL' : 'Base URL',
              hintText: browser
                  ? null
                  : api
                  ? 'https://provider.example/v1'
                  : 'http://127.0.0.1:11434/v1',
            ),
          ),
          if (browser) ...[
            const SizedBox(height: 8),
            const Text(
              'Use a gateway you control that allows this app’s origin and '
              'enforces its own billing limit.',
              style: TextStyle(color: muted),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: api ? _apiModel : _localModel,
            autocorrect: false,
            onChanged: local ? (_) => _resetLocalEstimateRanges() : null,
            decoration: const InputDecoration(labelText: 'Model'),
          ),
          if (local)
            LocalModelConnectionCheck(
              baseUrl: _localUrl,
              model: _localModel,
              onModelSelected: (model) {
                if (_localModel.text.trim() == model) return;
                _localModel.text = model;
                _resetLocalEstimateRanges();
              },
            ),
        ],
        if (api) ...[
          const SizedBox(height: 10),
          TextField(
            controller: _apiKey,
            autofillHints: null,
            keyboardType: TextInputType.visiblePassword,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            decoration: InputDecoration(
              labelText: browser
                  ? existingKey
                        ? 'Replace session token'
                        : 'Session token'
                  : existingKey
                  ? 'Replace API key'
                  : 'API key',
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    browser
                        ? 'Use a short-lived token from your gateway. '
                              'It is cleared when this page reloads.'
                        : _runtime.persistentVault
                        ? 'System vault'
                        : 'Key lasts for this session',
                    style: const TextStyle(color: muted),
                  ),
                ),
                if (existingKey)
                  TextButton(
                    onPressed: _deleteKey,
                    child: Text(browser ? 'Remove token' : 'Remove key'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _money(_inputRate, 'Input rate per million tokens'),
          const SizedBox(height: 10),
          _money(_outputRate, 'Output rate per million tokens'),
        ],
        if (api || local)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Request limits'),
            children: [
              TextField(
                controller: _inputTokens,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Maximum input tokens',
                ),
              ),
              TextField(
                controller: _outputTokens,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Maximum output tokens',
                ),
              ),
              if (api)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _completionTokens,
                  title: const Text('Use completion token limit'),
                  onChanged: (value) =>
                      setState(() => _completionTokens = value),
                ),
            ],
          ),
        if (api || local)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _metadata,
            title: const Text('Include optional context'),
            subtitle: const Text(
              'Timezone, custom categories and timing history',
            ),
            onChanged: (value) => setState(() => _metadata = value),
          ),
        if (local)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _confirmLocal,
            title: const Text('Confirm local requests'),
            onChanged: (value) => setState(() => _confirmLocal = value),
          ),
        if (local)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _localCaptureJsonSchema,
            title: const Text('Structured replies'),
            subtitle: const Text(
              'Use JSON Schema for capture, estimates and subtasks on compatible servers',
            ),
            onChanged: (value) =>
                setState(() => _localCaptureJsonSchema = value),
          ),
        if (media && (api || local))
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _mealVision,
            title: const Text('Meal photo suggestions'),
            subtitle: const Text('Review the image before sending'),
            onChanged: (value) => setState(() => _mealVision = value),
          ),
        if (api && media && _mealVision)
          TextField(
            controller: _imageTokens,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Maximum image input tokens',
              helperText: 'Use the configured model’s upper image token cost.',
              helperMaxLines: 2,
            ),
          ),
        if (api && media)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _cloudTranscription,
            title: const Text('Cloud transcription'),
            subtitle: const Text('Approve each recording before sending it'),
            onChanged: (value) => setState(() => _cloudTranscription = value),
          ),
        if (api && media && _cloudTranscription) ...[
          TextField(
            controller: _voiceModel,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Transcription model'),
          ),
          const SizedBox(height: 10),
          _money(_voiceCost, 'Maximum cost per recording'),
          const SizedBox(height: 4),
          const Text(
            'Use the provider’s highest price for a five-minute recording. '
            'Easy counts the full amount once sent.',
            style: TextStyle(color: muted),
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _estimates,
          title: const Text('Suggest durations'),
          onChanged: (value) => setState(() {
            _estimates = value;
            if (!value) _automatic = false;
          }),
        ),
        if (_estimates && local)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _localEstimateRanges,
            title: const Text('Suggest duration ranges'),
            subtitle: const Text(
              'Use with a local model that can return a structured range',
            ),
            onChanged: (value) => setState(() => _localEstimateRanges = value),
          ),
        if (_estimates && (api || local))
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _automatic,
            title: const Text('Use spare capacity'),
            subtitle: const Text('Prepare duration suggestions for review'),
            onChanged: (value) => setState(() => _automatic = value),
          ),
        if (_estimates && _automatic && (api || local))
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _adaptive,
            title: Text(
              api
                  ? 'Adjust to the spend forecast'
                  : 'Group estimates while active',
            ),
            subtitle: Text(
              api
                  ? 'Space up to 12 estimates a day according to the allowance'
                  : 'At least 20 minutes apart, up to six estimates a day',
            ),
            onChanged: (value) => setState(() => _adaptive = value),
          ),
        if (_error case final error?)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            onPressed: _saving
                ? null
                : _runtime.busy
                ? _runtime.cancelCurrent
                : _save,
            child: Text(
              _saving
                  ? 'Saving…'
                  : _runtime.busy
                  ? 'Stop request'
                  : 'Save settings',
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('AI settings'),
      backgroundColor: paper,
      surfaceTintColor: Colors.transparent,
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: _loading
              ? const CircularProgressIndicator()
              : _runtime.storageReady
              ? _settingsContent()
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 20),
                      child: Text('AI settings could not be loaded.'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: () {
                        setState(() => _loading = true);
                        _load(refresh: true);
                      },
                      child: const Text('Reload'),
                    ),
                  ],
                ),
        ),
      ),
    ),
  );
}
