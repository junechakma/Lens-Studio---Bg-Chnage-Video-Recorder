import 'dart:ui' as ui;
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_selfie_segmentation/google_mlkit_selfie_segmentation.dart';

/// Converts a [CameraImage] (NV21 on Android) to [InputImage] for ML Kit.
InputImage cameraImageToInputImage(
  CameraImage image,
  CameraDescription camera,
) {
  final rotation = InputImageRotationValue.fromRawValue(
        camera.sensorOrientation,
      ) ??
      InputImageRotation.rotation0deg;

  final format = InputImageFormatValue.fromRawValue(image.format.raw);

  // NV21 is a single plane on Android
  final plane = image.planes[0];

  return InputImage.fromBytes(
    bytes: plane.bytes,
    metadata: InputImageMetadata(
      size: ui.Size(image.width.toDouble(), image.height.toDouble()),
      rotation: rotation,
      format: format ?? InputImageFormat.nv21,
      bytesPerRow: plane.bytesPerRow,
    ),
  );
}

/// Holds the result of one segmentation pass.
class SegmentationResult {
  final SegmentationMask mask;
  final int frameWidth;
  final int frameHeight;

  const SegmentationResult({
    required this.mask,
    required this.frameWidth,
    required this.frameHeight,
  });
}

/// Service that owns the [SelfieSegmenter] and processes camera frames.
class SegmentationService {
  late final SelfieSegmenter _segmenter;
  bool _isProcessing = false;

  SegmentationService() {
    _segmenter = SelfieSegmenter(
      mode: SegmenterMode.stream,
      enableRawSizeMask: true,
    );
  }

  /// Returns null if a previous frame is still being processed (drop frame).
  Future<SegmentationResult?> process(
    CameraImage image,
    CameraDescription camera,
  ) async {
    if (_isProcessing) return null;
    _isProcessing = true;
    try {
      final inputImage = cameraImageToInputImage(image, camera);
      final mask = await _segmenter.processImage(inputImage);
      if (mask == null) return null;
      return SegmentationResult(
        mask: mask,
        frameWidth: image.width,
        frameHeight: image.height,
      );
    } catch (e) {
      debugPrint('Segmentation error: $e');
      return null;
    } finally {
      _isProcessing = false;
    }
  }

  Future<void> close() async {
    await _segmenter.close();
  }
}

/// Composites the person (from mask) over a background image using isolate.
/// Returns RGBA bytes ready for [ui.decodeImageFromPixels].
Future<Uint8List> compositeFrameIsolate(CompositeParams params) async {
  return compute(_doComposite, params);
}

class CompositeParams {
  final Uint8List yuv; // raw NV21 bytes
  final int frameW;
  final int frameH;
  final Float32List maskValues; // 0..1 per pixel (mask size)
  final int maskW;
  final int maskH;
  final Uint8List? bgRgba; // background image as RGBA bytes (bgW × bgH)
  final int bgW;
  final int bgH;

  const CompositeParams({
    required this.yuv,
    required this.frameW,
    required this.frameH,
    required this.maskValues,
    required this.maskW,
    required this.maskH,
    this.bgRgba,
    required this.bgW,
    required this.bgH,
  });
}

Uint8List _doComposite(CompositeParams p) {
  final out = Uint8List(p.frameW * p.frameH * 4);

  // Convert NV21 → RGBA (simplified; full YCbCr420 → RGB)
  final rgba = _nv21ToRgba(p.yuv, p.frameW, p.frameH);

  for (int py = 0; py < p.frameH; py++) {
    for (int px = 0; px < p.frameW; px++) {
      final fi = (py * p.frameW + px) * 4;

      // Sample mask (bilinear would be better, nearest is fine for stream)
      final mx = (px * p.maskW / p.frameW).round().clamp(0, p.maskW - 1);
      final my = (py * p.maskH / p.frameH).round().clamp(0, p.maskH - 1);
      final confidence = p.maskValues[my * p.maskW + mx]; // 0=bg, 1=person

      if (p.bgRgba != null && confidence < 0.5) {
        // Background pixel — sample from bg image
        final bx = (px * p.bgW / p.frameW).round().clamp(0, p.bgW - 1);
        final by = (py * p.bgH / p.frameH).round().clamp(0, p.bgH - 1);
        final bi = (by * p.bgW + bx) * 4;
        out[fi]     = p.bgRgba![bi];
        out[fi + 1] = p.bgRgba![bi + 1];
        out[fi + 2] = p.bgRgba![bi + 2];
        out[fi + 3] = 255;
      } else {
        // Person pixel — keep original
        out[fi]     = rgba[fi];
        out[fi + 1] = rgba[fi + 1];
        out[fi + 2] = rgba[fi + 2];
        out[fi + 3] = 255;
      }
    }
  }
  return out;
}

/// NV21 (YUV420sp) → RGBA conversion
Uint8List _nv21ToRgba(Uint8List yuv, int width, int height) {
  final rgba = Uint8List(width * height * 4);
  final frameSize = width * height;

  for (int j = 0; j < height; j++) {
    for (int i = 0; i < width; i++) {
      final y = yuv[j * width + i] & 0xFF;
      final uvIndex = frameSize + (j >> 1) * width + (i & ~1);
      final v = (yuv[uvIndex] & 0xFF) - 128;
      final u = (yuv[uvIndex + 1] & 0xFF) - 128;

      int r = (y + 1.402 * v).round().clamp(0, 255);
      int g = (y - 0.344136 * u - 0.714136 * v).round().clamp(0, 255);
      int b = (y + 1.772 * u).round().clamp(0, 255);

      final idx = (j * width + i) * 4;
      rgba[idx]     = r;
      rgba[idx + 1] = g;
      rgba[idx + 2] = b;
      rgba[idx + 3] = 255;
    }
  }
  return rgba;
}
