import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'paired_sync_transport.dart';
import 'sync_journal_types.dart';

const mailboxContentType = 'application/octet-stream';
const mailboxChanged = SyncJournalException(
  'The mailbox changed during this transfer. Refresh and try again.',
);
const invalidMailboxResponse = SyncJournalException(
  'The mailbox returned an invalid transfer response.',
);
final _strongEtag = RegExp(r'^"[a-f0-9]{64}"$');

String mailboxEtag(Uint8List bytes) => '"${sha256.convert(bytes)}"';

bool isMailboxEtag(String value) =>
    value.length == 66 && _strongEtag.hasMatch(value);

void validateMailboxWrite(
  SyncExchangeSlot slot,
  Uint8List bytes,
  String? priorVersion,
) {
  if (slot.incoming ||
      bytes.isEmpty ||
      bytes.length > slot.kind.maximumBytes ||
      priorVersion != null && !isMailboxEtag(priorVersion)) {
    throw const FormatException('Invalid mailbox publication.');
  }
}

SyncJournalException mailboxStatusError(int status) =>
    SyncJournalException(switch (status) {
      301 ||
      302 ||
      303 ||
      307 ||
      308 => 'The mailbox redirected this request. Confirm its HTTPS address.',
      401 || 403 => 'The mailbox did not accept this access token.',
      429 => 'The mailbox is busy. Wait a moment and try again.',
      >= 500 => 'The mailbox is unavailable. Try again when it is back online.',
      _ => 'The mailbox could not complete this transfer.',
    });
