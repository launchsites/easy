import 'src/attachment_contracts.dart';
import 'src/open_attachment_web.dart'
    if (dart.library.io) 'src/open_attachment_native.dart'
    as implementation;

export 'src/attachment_contracts.dart'
    show
        AttachmentFormat,
        AttachmentKind,
        AttachmentLimits,
        AttachmentRef,
        AttachmentStore,
        AttachmentStoreException,
        StreamingAttachmentStore,
        StoredAttachment;
export 'src/media_staging_contracts.dart';

bool get platformMediaAttachmentsAvailable =>
    implementation.mediaAttachmentsAvailable;

bool get platformVoiceRecordingAvailable =>
    implementation.voiceRecordingAvailable;

/// Opens app-managed local attachment storage. A null result means the
/// platform cannot persist these files.
Future<AttachmentStore?> openAttachmentStore({
  String? directoryPath,
  AttachmentLimits limits = const AttachmentLimits(),
}) async {
  limits.validate();
  return implementation.openDefaultAttachmentStore(
    limits: limits,
    directoryPath: directoryPath,
  );
}
