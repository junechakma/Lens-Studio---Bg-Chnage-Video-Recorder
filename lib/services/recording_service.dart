import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';

enum RecordingState { idle, recording, processing, saved, error }

/// Frame-capture based recording service.
///
/// Instead of using the camera's native recorder (which only captures raw
/// camera feed), this service accepts composited [ui.Image] frames and
/// encodes them into an MP4 via FFmpeg — producing a video with the
/// background replaced, exactly like Zoom/Meet.
///
/// Usage:
///   1. Call [startRecording] with desired fps and frame size.
///   2. On every composited frame, call [addFrame].
///   3. Call [stopRecording] to encode and get the output path.
///   4. Call [saveToGallery] to save to the device gallery.
class RecordingService {
  RecordingState state = RecordingState.idle;

  String? _framesDir;
  String? _outputPath;
  int _frameCount = 0;
  int _fps = 30;
  int _frameW = 1080;
  int _frameH = 1920;

  bool get isRecording => state == RecordingState.recording;

  // ── Start ────────────────────────────────────────────────────────────────────

  Future<void> startRecording({
    int fps = 30,
    int width = 1080,
    int height = 1920,
  }) async {
    if (state == RecordingState.recording) return;

    _fps = fps;
    _frameW = width;
    _frameH = height;
    _frameCount = 0;

    // Create a fresh temp dir for PNG frames
    final tmp = await getTemporaryDirectory();
    _framesDir = p.join(
      tmp.path,
      'lens_frames_${DateTime.now().millisecondsSinceEpoch}',
    );
    await Directory(_framesDir!).create(recursive: true);

    state = RecordingState.recording;
  }

  // ── Add frame ────────────────────────────────────────────────────────────────

  /// Call this with each composited [ui.Image] while recording.
  /// Saves it as a PNG frame to disk for FFmpeg to encode later.
  Future<void> addFrame(ui.Image frame) async {
    if (state != RecordingState.recording || _framesDir == null) return;

    final byteData = await frame.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return;

    final bytes = byteData.buffer.asUint8List();
    final framePath = p.join(
      _framesDir!,
      'frame_${_frameCount.toString().padLeft(6, '0')}.png',
    );

    await File(framePath).writeAsBytes(bytes);
    _frameCount++;
  }

  // ── Stop & encode ────────────────────────────────────────────────────────────

  /// Stop recording and encode frames → MP4 using FFmpeg.
  /// Returns the path to the encoded video, or null on failure.
  Future<String?> stopRecording() async {
    if (state != RecordingState.recording || _framesDir == null) return null;
    state = RecordingState.processing;

    if (_frameCount == 0) {
      state = RecordingState.idle;
      return null;
    }

    final tmp = await getTemporaryDirectory();
    _outputPath = p.join(
      tmp.path,
      'lens_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );

    // FFmpeg: read PNG sequence → encode H.264 MP4
    final inputPattern = p.join(_framesDir!, 'frame_%06d.png');
    final cmd = '-framerate $_fps '
        '-i "$inputPattern" '
        '-vf "scale=$_frameW:$_frameH" '
        '-c:v libx264 '
        '-pix_fmt yuv420p '
        '-preset ultrafast '
        '-crf 23 '
        '"$_outputPath"';

    final session = await FFmpegKit.execute(cmd);
    final rc = await session.getReturnCode();

    // Clean up frame PNGs
    try {
      await Directory(_framesDir!).delete(recursive: true);
    } catch (_) {}

    _framesDir = null;

    if (ReturnCode.isSuccess(rc)) {
      state = RecordingState.idle;
      return _outputPath;
    } else {
      final logs = await session.getAllLogsAsString();
      debugPrint('FFmpeg encode failed: $logs');
      state = RecordingState.error;
      return null;
    }
  }

  // ── Save to gallery ──────────────────────────────────────────────────────────

  Future<bool> saveToGallery() async {
    if (_outputPath == null) return false;
    try {
      await Gal.putVideo(_outputPath!);
      state = RecordingState.saved;
      return true;
    } catch (e) {
      state = RecordingState.error;
      return false;
    }
  }

  // ── Post-process: lighting filter ─────────────────────────────────────────────

  /// Apply brightness/contrast/saturation via FFmpeg eq filter after recording.
  Future<String?> applyLightingFilter({
    required String inputPath,
    required double brightness,
    required double contrast,
    required double saturation,
  }) async {
    final dir = await getTemporaryDirectory();
    final outputPath = p.join(
      dir.path,
      'lens_filtered_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );

    final b = brightness.clamp(-1.0, 1.0).toStringAsFixed(2);
    final c = contrast.clamp(0.5, 2.0).toStringAsFixed(2);
    final s = saturation.clamp(0.0, 2.0).toStringAsFixed(2);

    final cmd = '-i "$inputPath" '
        '-vf "eq=brightness=$b:contrast=$c:saturation=$s" '
        '-c:a copy '
        '-preset ultrafast '
        '"$outputPath"';

    final session = await FFmpegKit.execute(cmd);
    final rc = await session.getReturnCode();

    if (ReturnCode.isSuccess(rc)) return outputPath;
    return null;
  }
}
