import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../storage/src/attachment_contracts.dart';
import '../../storage/src/attachment_media.dart';
import 'vision_image.dart';

Future<({Uint8List bytes, int width, int height})> encodeVisionPixels(
  Uint8List original,
  Uint8List Function(Uint8List encoded) pixelChunks,
) async {
  // Web ImageDescriptor cannot read encoded dimensions. Bound the encoded
  // header before the first decode, then check the actual frame too.
  final AttachmentFormat format;
  try {
    format = inspectAttachmentBytes(
      original,
      maxPhotoPixels: AiVisionImage.maxSourcePixels,
    );
  } on AttachmentPhotoTooLarge {
    throw const AiVisionImageException(AiVisionImageFailure.sourceTooLarge);
  }
  if (format.kind != AttachmentKind.photo) {
    throw const AiVisionImageException(AiVisionImageFailure.invalidImage);
  }
  final codec = await ui.instantiateImageCodec(original);
  ui.Image? source;
  try {
    source = (await codec.getNextFrame()).image;
    final width = source.width;
    final height = source.height;
    if (width < 1 || height < 1) {
      throw const AiVisionImageException(AiVisionImageFailure.invalidImage);
    }
    if (height > AiVisionImage.maxSourcePixels ~/ width) {
      throw const AiVisionImageException(AiVisionImageFailure.sourceTooLarge);
    }
    final fullSize = math.max(width, height);
    var edge = math.min(fullSize, AiVisionImage.maxEdge);
    while (true) {
      final w = math.max(1, width * edge ~/ fullSize);
      final h = math.max(1, height * edge ~/ fullSize);
      final bytes = await _encodeFrame(source, w, h);
      final clean = pixelChunks(bytes);
      if (clean.length <= AiVisionImage.maxBytes) {
        return (bytes: clean, width: w, height: h);
      }
      if (edge <= 128) {
        throw const AiVisionImageException(
          AiVisionImageFailure.derivativeTooLarge,
        );
      }
      edge = math.max(128, edge * 3 ~/ 4);
    }
  } finally {
    source?.dispose();
    codec.dispose();
  }
}

Future<Uint8List> _encodeFrame(ui.Image source, int width, int height) async {
  final frame = ui.PictureRecorder();
  ui.Canvas(frame).drawImageRect(
    source,
    ui.Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final picture = frame.endRecording();
  ui.Image? derivative;
  try {
    derivative = await picture.toImage(width, height);
    final png = await derivative.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) {
      throw const AiVisionImageException(AiVisionImageFailure.invalidImage);
    }
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    derivative?.dispose();
    picture.dispose();
  }
}
