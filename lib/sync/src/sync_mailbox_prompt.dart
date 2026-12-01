import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../../ui_theme.dart';
import 'sync_mailbox_configuration.dart';

Future<SyncMailboxConfiguration?> chooseSyncMailbox(
  BuildContext context, {
  Uri? currentAddress,
}) => showDialog<SyncMailboxConfiguration>(
  context: context,
  builder: (_) => _MailboxPrompt(address: currentAddress),
);

class _MailboxPrompt extends StatefulWidget {
  const _MailboxPrompt({this.address});

  final Uri? address;

  @override
  State<_MailboxPrompt> createState() => _MailboxPromptState();
}

class _MailboxPromptState extends State<_MailboxPrompt> {
  late final _address = TextEditingController(text: widget.address?.toString());
  final _token = TextEditingController();
  String? _error;

  void _submit() {
    final SyncMailboxConfiguration configuration;
    try {
      configuration = SyncMailboxConfiguration(
        address: _address.text,
        token: _token.text,
      );
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    _token.clear();
    Navigator.of(context).pop(configuration);
  }

  @override
  void dispose() {
    _address.dispose();
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Use an HTTPS mailbox'),
    constraints: const BoxConstraints(maxWidth: 520),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Enter the address and access token from your mailbox operator. Easy contacts it when you send or open changes.',
          style: contentMetadataStyle,
        ),
        if (kIsWeb && Uri.base.scheme == 'https') ...[
          const SizedBox(height: 8),
          Text(
            'Your operator needs to allow ${Uri.base.origin}.',
            style: contentMetadataStyle,
          ),
        ],
        const SizedBox(height: 14),
        TextField(
          controller: _address,
          autofocus: true,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          autofillHints: null,
          autocorrect: false,
          enableSuggestions: false,
          maxLength: 500,
          decoration: const InputDecoration(
            labelText: 'HTTPS address',
            counterText: '',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _token,
          obscureText: true,
          autofillHints: null,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          maxLength: 80,
          decoration: const InputDecoration(
            labelText: 'Access token',
            counterText: '',
          ),
        ),
        if (_error case final error?) ...[
          const SizedBox(height: 10),
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: contentMetadataStyle.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Use mailbox')),
    ],
  );
}
