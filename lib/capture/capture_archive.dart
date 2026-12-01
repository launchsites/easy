import '../storage/attachment_store.dart';

class CaptureArchiveEntry {
  const CaptureArchiveEntry({
    required this.id,
    required this.text,
    required this.capturedAt,
    this.revision = 1,
    this.applied = false,
    this.audio,
    this.voiceTranscript = false,
  }) : assert(!voiceTranscript || audio != null);

  final String id;
  final String text;
  final DateTime capturedAt;
  final int revision;
  final bool applied;
  final AttachmentRef? audio;
  final bool voiceTranscript;

  CaptureArchiveEntry revised(String text, {bool voiceTranscript = false}) =>
      CaptureArchiveEntry(
        id: id,
        text: text,
        capturedAt: capturedAt,
        revision: revision + 1,
        audio: audio,
        voiceTranscript: voiceTranscript,
      );

  CaptureArchiveEntry markApplied() => CaptureArchiveEntry(
    id: id,
    text: text,
    capturedAt: capturedAt,
    revision: revision,
    applied: true,
    audio: audio,
    voiceTranscript: voiceTranscript,
  );

  factory CaptureArchiveEntry.fromJson(Map<String, dynamic> json) {
    final audio = json['audio'];
    final ref = audio == null
        ? null
        : AttachmentRef.fromJson(audio as Map<String, dynamic>);
    if (ref != null && ref.format.kind != AttachmentKind.audio) {
      throw const FormatException(
        'A voice capture requires an audio attachment.',
      );
    }
    return CaptureArchiveEntry(
      id: json['id'] as String,
      text: json['text'] as String,
      // Relative-date review uses the capture's local clock components.
      capturedAt: DateTime.parse(json['capturedAt'] as String).toLocal(),
      revision: json['revision'] as int? ?? 1,
      applied: json['applied'] as bool? ?? false,
      audio: ref,
      voiceTranscript: ref != null && json['voiceTranscript'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'capturedAt': capturedAt.toUtc().toIso8601String(),
    'revision': revision,
    'applied': applied,
    if (audio != null) 'audio': audio!.toJson(),
    if (voiceTranscript) 'voiceTranscript': true,
  };
}
