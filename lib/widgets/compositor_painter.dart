import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_mlkit_selfie_segmentation/google_mlkit_selfie_segmentation.dart';

/// Paints a composited frame: person from camera over a background image.
/// Handles rotation for portrait (Shorts/TikTok) recording.
class CompositorPainter extends CustomPainter {
  final ui.Image? cameraFrame;
  final ui.Image? mask;
  final ui.Image? background;
  final bool isFrontCamera;
  final int sensorOrientation; // Usually 90 or 270 on Android

  CompositorPainter({
    required this.cameraFrame,
    required this.mask,
    required this.background,
    this.isFrontCamera = true,
    this.sensorOrientation = 0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (cameraFrame == null) return;

    final paint = Paint()..filterQuality = FilterQuality.medium;
    final dst = Rect.fromLTWH(0, 0, size.width, size.height);

    // ── Step 1: Draw background (always fills the portrait size) ──────────
    if (background != null) {
      canvas.drawImageRect(
        background!,
        Rect.fromLTWH(0, 0, background!.width.toDouble(), background!.height.toDouble()),
        dst,
        paint,
      );
    } else {
      // Black background if none selected
      canvas.drawRect(dst, Paint()..color = Colors.black);
    }

    // ── Step 2: Draw camera frame + mask with rotation ────────────────────
    canvas.save();
    
    // Apply mirroring for front camera (selfie mode)
    if (isFrontCamera) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }

    // Apply rotation for portrait mode
    // Most Android front cameras have sensorOrientation = 270.
    // If we want a portrait (9:16) video from a landscape (16:9) frame:
    if (sensorOrientation != 0) {
      canvas.translate(size.width / 2, size.height / 2);
      canvas.rotate(sensorOrientation * math.pi / 180);
      
      // If rotated 90 or 270, the drawing area is now swapped (height x width)
      if (sensorOrientation % 180 != 0) {
        canvas.translate(-size.height / 2, -size.width / 2);
      } else {
        canvas.translate(-size.width / 2, -size.height / 2);
      }
    }

    // The 'drawRect' should fill the area correctly. 
    // If we rotated, we are drawing a landscape frame into a landscape coordinate system
    // that then gets mapped back to the portrait screen.
    final drawRect = (sensorOrientation % 180 != 0) 
        ? Rect.fromLTWH(0, 0, size.height, size.width) 
        : dst;

    if (mask == null) {
      canvas.drawImageRect(
        cameraFrame!,
        Rect.fromLTWH(0, 0, cameraFrame!.width.toDouble(), cameraFrame!.height.toDouble()),
        drawRect,
        paint,
      );
    } else {
      canvas.saveLayer(drawRect, Paint());
      
      canvas.drawImageRect(
        cameraFrame!,
        Rect.fromLTWH(0, 0, cameraFrame!.width.toDouble(), cameraFrame!.height.toDouble()),
        drawRect,
        paint,
      );

      canvas.drawImageRect(
        mask!,
        Rect.fromLTWH(0, 0, mask!.width.toDouble(), mask!.height.toDouble()),
        drawRect,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..filterQuality = FilterQuality.medium,
      );
      
      canvas.restore();
    }

    canvas.restore();
  }

  static Future<ui.Image> buildMaskImage(SegmentationMask mask) async {
    final values = mask.confidences;
    final w = mask.width;
    final h = mask.height;
    final pixels = Uint8List(w * h * 4);

    for (int i = 0; i < values.length; i++) {
      final raw = values[i].clamp(0.0, 1.0);
      final alpha = (raw * 255).round().clamp(0, 255);
      final idx = i * 4;
      pixels[idx]     = 255;
      pixels[idx + 1] = 255;
      pixels[idx + 2] = 255;
      pixels[idx + 3] = alpha;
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
      old.background != background ||
      old.sensorOrientation != sensorOrientation;
}
