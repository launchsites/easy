import '../storage/src/attachment_contracts.dart';

const noteImageLimit = 8;
const noteImagesByteLimit = 64 * 1024 * 1024;
const _imageKeys = {'id', 'format', 'mimeType', 'byteLength'};

List<AttachmentRef> readNoteImages(Object? value) {
  if (value == null) return const [];
  if (value is! List || value.length > noteImageLimit) {
    throw const FormatException('Invalid note photo list.');
  }
  return validatedNoteImages(
    value.map((raw) {
      if (raw is! Map<String, dynamic> ||
          raw.length != _imageKeys.length ||
          !raw.keys.every(_imageKeys.contains)) {
        throw const FormatException('Invalid note photo reference.');
      }
      final image = AttachmentRef.fromJson(raw);
      if (raw['mimeType'] != image.mimeType) {
        throw const FormatException('Invalid note photo media type.');
      }
      return image;
    }),
  );
}

List<AttachmentRef> validatedNoteImages(Iterable<AttachmentRef> images) {
  final result = <AttachmentRef>[];
  final ids = <String>{};
  var bytes = 0;
  for (final image in images) {
    if (image.format.kind != AttachmentKind.photo ||
        result.length >= noteImageLimit ||
        image.byteLength > noteImagesByteLimit - bytes ||
        !ids.add(image.id)) {
      throw const FormatException('Invalid note photo reference or limit.');
    }
    result.add(image);
    bytes += image.byteLength;
  }
  return result.isEmpty ? const [] : List.unmodifiable(result);
}
