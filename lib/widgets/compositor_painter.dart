import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_mlkit_selfie_segmentation/google_mlkit_selfie_segmentation.dart';

/// Paints a composited frame: person from camera over a background image.
/// Use this inside a [CustomPaint] widget to replace [CameraPreview]
/// when you want real-time background replacement rendered on canvas.
///
/// Usage:
/// ```dart
/// CustomPaint(
///   painter: CompositorPainter(
///     cameraFrame: _currentUiImage,
///     mask: _maskImage,        // pre-built via buildMaskImage()
///     background: _bgImage,
///     isFrontCamera: true,
///   ),
///   size: Size.infinite,
/// )
/// ```
class CompositorPainter extends CustomPainter {
  final ui.Image? cameraFrame;

  /// Pre-built grayscale-alpha mask (use [buildMaskImage] to create).
  final ui.Image? mask;
  final ui.Image? background;
  final bool isFrontCamera;

  CompositorPainter({
    required this.cameraFrame,
    required this.mask,
    required this.background,
    this.isFrontCamera = true,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (cameraFrame == null) return;

    final dst = Rect.fromLTWH(0, 0, size.width, size.height);

    // Mirror front camera horizontally (selfie mode)
    if (isFrontCamera) {
      canvas.save();
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }

    if (mask == null || background == null) {
      // No segmentation/bg — just draw camera frame
      canvas.drawImageRect(
        cameraFrame!,
        Rect.fromLTWH(0, 0,
            cameraFrame!.width.toDouble(), cameraFrame!.height.toDouble()),
        dst,
        Paint()..filterQuality = FilterQuality.medium,
      );
    } else {
      // ── Step 1: Draw background ──────────────────────────────────────────
      canvas.drawImageRect(
        background!,
        Rect.fromLTWH(0, 0,
            background!.width.toDouble(), background!.height.toDouble()),
        dst,
        Paint()..filterQuality = FilterQuality.medium,
      );

      // ── Step 2: Draw camera frame cut to person shape ────────────────────
      // saveLayer creates an offscreen buffer for the blend operations
      canvas.saveLayer(dst, Paint());

      // Draw the full camera frame
      canvas.drawImageRect(
        cameraFrame!,
        Rect.fromLTWH(0, 0,
            cameraFrame!.width.toDouble(), cameraFrame!.height.toDouble()),
        dst,
        Paint()..filterQuality = FilterQuality.medium,
      );

      // Apply the mask with dstIn: keeps only pixels where mask is opaque (person)
      canvas.drawImageRect(
        mask!,
        Rect.fromLTWH(0, 0,
            mask!.width.toDouble(), mask!.height.toDouble()),
        dst,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..filterQuality = FilterQuality.medium,
      );

      canvas.restore(); // merge composited person on top of bg
    }

    if (isFrontCamera) canvas.restore();
  }

  /// Convert ML Kit mask confidences → [ui.Image] (grayscale alpha mask).
  /// Call this once per new mask in an async context, then pass to [CompositorPainter].
  static Future<ui.Image> buildMaskImage(SegmentationMask mask) async {
    final values = mask.confidences;
    final w = mask.width;
    final h = mask.height;
    final pixels = Uint8List(w * h * 4);

    for (int i = 0; i < values.length; i++) {
      // Soften edges: use smoothstep-like ramp instead of hard 0/1
      final raw = values[i].clamp(0.0, 1.0);
      final alpha = (raw * 255).round().clamp(0, 255);
      final idx = i * 4;
      pixels[idx]     = 255; // R
      pixels[idx + 1] = 255; // G
      pixels[idx + 2] = 255; // B
      pixels[idx + 3] = alpha; // A = person confidence
    }

    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels, w, h, ui.PixelFormat.rgba8888, (img) {
      completer.complete(img);
    });
    return completer.future;
  }

  @override
  bool shouldRepaint(CompositorPainter old) =>
      old.cameraFrame != cameraFrame ||
      old.mask != mask ||
      old.background != background;
}
