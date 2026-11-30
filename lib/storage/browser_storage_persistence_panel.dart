import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../ui_theme.dart';
import 'src/browser_storage_persistence_stub.dart'
    if (dart.library.js_interop) 'src/browser_storage_persistence_web.dart'
    as platform;

class BrowserStoragePersistencePanel extends StatefulWidget {
  const BrowserStoragePersistencePanel({
    this.enabled = true,
    this.read = platform.readStoragePersistence,
    this.request = platform.requestStoragePersistence,
    super.key,
  });

  final bool enabled;

  /// Null means that the browser does not provide the storage permission API.
  final Future<bool?> Function() read;
  final Future<bool?> Function() request;

  @override
  State<BrowserStoragePersistencePanel> createState() =>
      _BrowserStoragePersistencePanelState();
}

enum _StorageStatus {
  checking('Checking browser storage…'),
  available('Request protection from automatic browser storage cleanup.'),
  requesting('Requesting persistent storage…'),
  persistent(
    'Persistent storage is enabled. Browser settings can clear this workspace.',
  ),
  denied('The browser declined persistent storage.'),
  unsupported('Persistent storage is unavailable in this browser.'),
  checkFailed('Browser storage status could not be checked.'),
  requestFailed('Persistent storage could not be requested.');

  const _StorageStatus(this.message);
  final String message;
}

class _BrowserStoragePersistencePanelState
    extends State<BrowserStoragePersistencePanel> {
  _StorageStatus? _status;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    if (_status == _StorageStatus.checking ||
        (_status != null && !widget.enabled)) {
      return;
    }
    setState(() => _status = _StorageStatus.checking);
    final status = await _evaluate(
      widget.read,
      whenFalse: _StorageStatus.available,
      whenFailed: _StorageStatus.checkFailed,
    );
    if (mounted) setState(() => _status = status);
  }

  Future<void> _request() async {
    if (!widget.enabled || _status == _StorageStatus.requesting) return;
    setState(() => _status = _StorageStatus.requesting);
    final status = await _evaluate(
      widget.request,
      whenFalse: _StorageStatus.denied,
      whenFailed: _StorageStatus.requestFailed,
    );
    if (mounted) setState(() => _status = status);
  }

  Future<_StorageStatus> _evaluate(
    Future<bool?> Function() operation, {
    required _StorageStatus whenFalse,
    required _StorageStatus whenFailed,
  }) async {
    try {
      return switch (await operation()) {
        true => _StorageStatus.persistent,
        false => whenFalse,
        null => _StorageStatus.unsupported,
      };
    } on Object {
      return whenFailed;
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status ?? _StorageStatus.checking;
    final action = switch (status) {
      _StorageStatus.available ||
      _StorageStatus.denied ||
      _StorageStatus.requestFailed => ('Request persistent storage', _request),
      _StorageStatus.checkFailed => ('Check again', _read),
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            header: true,
            child: const Text('Browser storage', style: sectionHeadingStyle),
          ),
          const SizedBox(height: 7),
          Semantics(
            container: true,
            liveRegion: true,
            child: Text(status.message, style: contentMetadataStyle),
          ),
          if (action case (final label, final onPressed)) ...[
            const SizedBox(height: 11),
            OutlinedButton(
              onPressed: widget.enabled ? onPressed : null,
              child: Text(label),
            ),
          ],
        ],
      ),
    );
  }
}
