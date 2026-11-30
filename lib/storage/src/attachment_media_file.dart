import 'dart:io';

import 'attachment_contracts.dart';
import 'attachment_media.dart';

export 'attachment_media.dart' show checkAttachmentType;

AttachmentFormat inspectAttachment(File file, int length) {
  final handle = file.openSync();
  try {
    return inspectAttachmentHandle(handle, length);
  } finally {
    handle.closeSync();
  }
}

AttachmentFormat inspectAttachmentHandle(RandomAccessFile handle, int length) =>
    inspectAttachmentContent(length, (offset, count) {
      handle.setPositionSync(offset);
      return handle.readSync(count);
    });
