import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'local_model_connection.dart';

typedef LocalModelCheck = Future<LocalModelConnectionResult> Function(
  String baseUrl, {
  Future<void>? cancelled,
});

class LocalModelConnectionCheck extends StatefulWidget {
  const LocalModelConnectionCheck({
    required this.baseUrl,
    required this.model,
    required this.onModelSelected,
    this.check = checkLocalModelConnection,
    super.key,
  });

  final TextEditingController baseUrl;
  final TextEditingController model;
  final ValueChanged<String> onModelSelected;
  final LocalModelCheck check;

  @override
  State<LocalModelConnectionCheck> createState() =>
      _LocalModelConnectionCheckState();
}

class _LocalModelConnectionCheckState extends State<LocalModelConnectionCheck> {
  Completer<void>? _cancel;
  LocalModelConnectionResult? _result;
  late String _address;

  @override
  void initState() {
    super.initState();
    _address = widget.baseUrl.text.trim();
    widget.baseUrl.addListener(_changeAddress);
  }

  @override
  void didUpdateWidget(LocalModelConnectionCheck previous) {
    super.didUpdateWidget(previous);
    if (previous.baseUrl != widget.baseUrl) {
      previous.baseUrl.removeListener(_changeAddress);
      widget.baseUrl.addListener(_changeAddress);
      _address = widget.baseUrl.text.trim();
      _cancel?.complete();
      _cancel = null;
      _result = null;
    }
  }

  @override
  void dispose() {
    widget.baseUrl.removeListener(_changeAddress);
    _cancel?.complete();
    super.dispose();
  }

  void _changeAddress() {
    final next = widget.baseUrl.text.trim();
    if (next == _address) return;
    _address = next;
    if (_cancel == null && _result == null) return;
    _cancel?.complete();
    setState(() {
      _cancel = null;
      _result = null;
    });
  }

  Future<void> _check() async {
    final cancel = Completer<void>();
    setState(() {
      _cancel = cancel;
      _result = null;
    });
    final result = await widget.check(_address, cancelled: cancel.future);
    if (!mounted || !identical(_cancel, cancel)) return;
    setState(() {
      _cancel = null;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: _cancel == null ? _check : null,
          icon: const Icon(Icons.link, size: 18),
          label: Text(_cancel == null ? 'Check connection' : 'Checking…'),
        ),
        if (result != null)
          ValueListenableBuilder(
            valueListenable: widget.model,
            builder: (context, value, _) {
              final entered = value.text.trim();
              final selected = result.models.contains(entered);
              return Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _statusMessage(result, selected, entered.isNotEmpty),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (result.models.isNotEmpty &&
                      (!selected || result.models.length > 1))
                    PopupMenuButton<String>(
                      onSelected: widget.onModelSelected,
                      itemBuilder: (_) => [
                        for (final model in result.models)
                          PopupMenuItem(
                            value: model,
                            child: Text(
                              model,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                        child: Text('Choose listed model'),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }

  String _statusMessage(
    LocalModelConnectionResult result,
    bool selected,
    bool hasModel,
  ) {
    return switch (result.status) {
      LocalModelConnectionStatus.reachable when selected => 'Model is listed.',
      LocalModelConnectionStatus.reachable when result.models.isEmpty =>
        'The runtime listed no compatible models.',
      LocalModelConnectionStatus.reachable when hasModel =>
        'Model ID differs from the list.',
      LocalModelConnectionStatus.reachable => 'Local runtime responded.',
      LocalModelConnectionStatus.invalidAddress => 'Enter a loopback URL.',
      LocalModelConnectionStatus.unavailable =>
        'The local runtime could not be reached.',
      LocalModelConnectionStatus.timedOut =>
        'The local runtime took too long to respond.',
      LocalModelConnectionStatus.busy =>
        'The local runtime is loading or busy.',
      LocalModelConnectionStatus.authenticationRequired =>
        'The runtime refused an anonymous connection.',
      LocalModelConnectionStatus.listUnsupported =>
        'Model listing is unavailable. Enter the model manually.',
      LocalModelConnectionStatus.invalidResponse =>
        'The runtime returned an unsupported model list.',
      LocalModelConnectionStatus.cancelled => 'Connection check stopped.',
    };
  }
}
