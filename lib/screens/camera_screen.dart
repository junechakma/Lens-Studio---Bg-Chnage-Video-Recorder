import 'dart:async';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/models.dart';
import '../services/segmentation_service.dart';
import '../services/recording_service.dart';
import '../widgets/background_selector.dart';
import '../widgets/compositor_painter.dart';
import '../widgets/lighting_filter_selector.dart';
import '../widgets/record_button.dart';

class CameraScreen extends StatefulWidget {
  final List<CameraDescription> cameras;
  const CameraScreen({super.key, required this.cameras});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  // ── Camera ───────────────────────────────────────────────────────────────────
  CameraController? _cameraController;
  int _cameraIndex = 0;
  bool _cameraReady = false;

  // ── Segmentation ─────────────────────────────────────────────────────────────
  final _segmentationService = SegmentationService();
  bool _segmentationBusy = false;

  // ── Composited frame ─────────────────────────────────────────────────────────
  /// The latest decoded camera frame as ui.Image (displayed via CustomPaint)
  ui.Image? _cameraUiImage;

  /// The latest mask decoded as ui.Image (alpha cutout)
  ui.Image? _maskUiImage;

  // ── Background ───────────────────────────────────────────────────────────────
  BackgroundEnvironment _selectedBg = kPresetBackgrounds[0];
  ui.Image? _bgImage;
  bool _bgLoading = false;

  // ── Lighting ─────────────────────────────────────────────────────────────────
  LightingFilter _selectedFilter = kLightingFilters[0];

  // ── Recording ────────────────────────────────────────────────────────────────
  final _recordingService = RecordingService();
  bool _isRecording = false;
  String? _lastSavedPath;
  Duration _recordDuration = Duration.zero;
  Timer? _recordTimer;

  // ── UI State ─────────────────────────────────────────────────────────────────
  bool _showControls = true;
  bool _isSaving = false;
  String? _toastMessage;

  // ── Target preview size for frame capture ────────────────────────────────────
  static const int _captureW = 720;
  static const int _captureH = 1280;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _requestPermissionsAndInit();
  }

  Future<void> _requestPermissionsAndInit() async {
    // Camera is the only hard requirement.
    // Microphone is nice-to-have; storage is NOT needed on Android 13+
    // (gal handles its own media permissions internally).
    final camera = await Permission.camera.request();
    await Permission.microphone.request(); // best-effort

    if (camera == PermissionStatus.granted ||
        camera == PermissionStatus.limited) {
      await _initCamera();
    } else {
      _showToast('Camera permission is required to continue');
    }
  }

  Future<void> _initCamera() async {
    if (widget.cameras.isEmpty) return;

    // Prefer front camera (Meet/Zoom-style selfie view)
    _cameraIndex = widget.cameras.indexWhere(
      (c) => c.lensDirection == CameraLensDirection.front,
    );
    if (_cameraIndex < 0) _cameraIndex = 0;

    await _setupController(_cameraIndex);
  }

  Future<void> _setupController(int index) async {
    final old = _cameraController;
    if (old != null) {
      try { await old.stopImageStream(); } catch (_) {}
      try { await old.dispose(); } catch (_) {}
    }

    // Try NV21 first (Android preferred), fall back to yuv420 for wider
    // device compatibility (some Qualcomm/gralloc configs reject NV21).
    CameraController controller = CameraController(
      widget.cameras[index],
      ResolutionPreset.medium, // medium = ~720p, faster than high for compositing
      imageFormatGroup: ImageFormatGroup.nv21,
      enableAudio: false,
    );

    _cameraController = controller;

    try {
      await controller.initialize();
      await controller.startImageStream(_onCameraFrame);
      if (mounted) setState(() => _cameraReady = true);
    } catch (e) {
      debugPrint('NV21 init failed, trying yuv420: $e');
      // Fallback: try yuv420
      try {
        await controller.dispose();
      } catch (_) {}
      controller = CameraController(
        widget.cameras[index],
        ResolutionPreset.medium,
        imageFormatGroup: ImageFormatGroup.yuv420,
        enableAudio: false,
      );
      _cameraController = controller;
      try {
        await controller.initialize();
        await controller.startImageStream(_onCameraFrame);
        if (mounted) setState(() => _cameraReady = true);
      } catch (e2) {
        debugPrint('Camera init failed completely: $e2');
        if (mounted) _showToast('Camera failed to start: $e2');
      }
    }
  }

  // ── Frame pipeline ────────────────────────────────────────────────────────────

  void _onCameraFrame(CameraImage image) async {
    if (_segmentationBusy) return;
    _segmentationBusy = true;

    try {
      // 1. Decode camera frame bytes → ui.Image for canvas painting
      final frameImage = await _decodeNv21ToUiImage(image);

      // 2. Run ML Kit segmentation
      final result = await _segmentationService.process(
        image,
        widget.cameras[_cameraIndex],
      );

      // 3. Convert mask → ui.Image (alpha channel)
      ui.Image? maskImage;
      if (result != null) {
        maskImage = await CompositorPainter.buildMaskImage(result.mask);
      }

      if (mounted) {
        setState(() {
          _cameraUiImage?.dispose();
          _cameraUiImage = frameImage;
          _maskUiImage?.dispose();
          _maskUiImage = maskImage;
        });

        // 4. If recording, capture this composited frame
        if (_isRecording && frameImage != null) {
          await _captureCompositeFrame(frameImage, maskImage);
        }
      }
    } finally {
      _segmentationBusy = false;
    }
  }

  /// Decodes NV21 camera frame → ui.Image using Flutter's codec.
  Future<ui.Image?> _decodeNv21ToUiImage(CameraImage image) async {
    try {
      final plane = image.planes[0];
      final bytes = plane.bytes;

      // Convert NV21 → JPEG via platform channel is not available directly.
      // Instead use the camera's JPEG stream if needed, or decode via image package.
      // For display purposes we use the raw bytes through decodeImageFromPixels.
      // Since NV21 is YUV, we convert it to RGBA first (reuse segmentation helper).
      final rgba = _nv21ToRgba(bytes, image.width, image.height);

      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        rgba,
        image.width,
        image.height,
        ui.PixelFormat.rgba8888,
        (img) => completer.complete(img),
      );
      return completer.future;
    } catch (e) {
      debugPrint('Frame decode error: $e');
      return null;
    }
  }

  /// NV21 → RGBA (simplified YCbCr420sp → RGB)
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

  // ── Composited frame capture for recording ────────────────────────────────────

  Future<void> _captureCompositeFrame(ui.Image frame, ui.Image? mask) async {
    // Render the composited frame off-screen using PictureRecorder
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    final painter = CompositorPainter(
      cameraFrame: frame,
      mask: _selectedBg.assetPath.isEmpty ? null : mask,
      background: _selectedBg.assetPath.isEmpty ? null : _bgImage,
      isFrontCamera: widget.cameras[_cameraIndex].lensDirection ==
          CameraLensDirection.front,
      sensorOrientation: widget.cameras[_cameraIndex].sensorOrientation,
    );

    // Apply lighting filter (tint overlay)
    final size = Size(_captureW.toDouble(), _captureH.toDouble());
    painter.paint(canvas, size);

    // Tint overlay for lighting
    if (_selectedFilter.tintOpacity > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width, size.height),
        Paint()
          ..color = _selectedFilter.tint.withValues(alpha: _selectedFilter.tintOpacity),
      );
    }

    final picture = recorder.endRecording();
    final composited = await picture.toImage(_captureW, _captureH);

    await _recordingService.addFrame(composited);
    composited.dispose();
    picture.dispose();
  }

  // ── Background loading ────────────────────────────────────────────────────────

  Future<void> _loadBackground(BackgroundEnvironment bg) async {
    if (bg.assetPath.isEmpty) {
      setState(() {
        _selectedBg = bg;
        _bgImage = null;
      });
      return;
    }

    setState(() {
      _bgLoading = true;
      _selectedBg = bg;
    });

    try {
      final data = await rootBundle.load(bg.assetPath);
      final bytes = data.buffer.asUint8List();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      setState(() {
        _bgImage = frame.image;
        _bgLoading = false;
      });
    } catch (e) {
      debugPrint('BG load error: $e');
      setState(() => _bgLoading = false);
    }
  }

  // ── Recording ─────────────────────────────────────────────────────────────────

  Future<void> _toggleRecording() async {
    if (!_isRecording) {
      await _recordingService.startRecording(
        fps: 24,
        width: _captureW,
        height: _captureH,
      );
      setState(() {
        _isRecording = true;
        _recordDuration = Duration.zero;
      });
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        setState(() => _recordDuration += const Duration(seconds: 1));
      });
    } else {
      _recordTimer?.cancel();
      setState(() => _isRecording = false);
      _showToast('⏳ Encoding video…');
      final path = await _recordingService.stopRecording();
      setState(() => _lastSavedPath = path);
      if (path != null) {
        _showSaveDialog(path);
      } else {
        _showToast('❌ Encoding failed');
      }
    }
  }

  Future<void> _saveVideo() async {
    setState(() => _isSaving = true);
    final ok = await _recordingService.saveToGallery();
    setState(() => _isSaving = false);
    _showToast(ok ? '✅ Saved to gallery!' : '❌ Save failed');
  }

  // ── Camera flip ───────────────────────────────────────────────────────────────

  Future<void> _flipCamera() async {
    if (widget.cameras.length < 2) return;
    final next = (_cameraIndex + 1) % widget.cameras.length;
    setState(() => _cameraReady = false);
    await _setupController(next);
    _cameraIndex = next;
  }

  // ── UI helpers ────────────────────────────────────────────────────────────────

  void _showToast(String msg) {
    setState(() => _toastMessage = msg);
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) setState(() => _toastMessage = null);
    });
  }

  void _showSaveDialog(String path) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141820),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 24),
            const Text('🎬', style: TextStyle(fontSize: 40)),
            const SizedBox(height: 12),
            Text(
              'Video Recorded!',
              style: GoogleFonts.dmSans(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _formatDuration(_recordDuration),
              style: GoogleFonts.dmMono(
                fontSize: 14,
                color: Colors.white54,
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.pop(context);
                  _saveVideo();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF00E5FF),
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  'Save to Gallery',
                  style: GoogleFonts.dmSans(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                'Discard',
                style: GoogleFonts.dmSans(color: Colors.white38),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () => setState(() => _showControls = !_showControls),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // ── Composited Preview Layer ───────────────────────────────────────
            if (_cameraReady)
              _buildCompositorPreview()
            else
              const Center(
                child: CircularProgressIndicator(color: Color(0xFF00E5FF)),
              ),

            // ── Top bar ────────────────────────────────────────────────────────
            _buildTopBar(),

            // ── Bottom controls ────────────────────────────────────────────────
            if (_showControls) _buildBottomControls(),

            // ── Recording indicator ────────────────────────────────────────────
            if (_isRecording) _buildRecordingBadge(),

            // ── Toast ──────────────────────────────────────────────────────────
            if (_toastMessage != null) _buildToast(),

            // ── BG loading spinner ─────────────────────────────────────────────
            if (_bgLoading)
              Positioned(
                top: 100,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFF00E5FF),
                          ),
                        ),
                        SizedBox(width: 10),
                        Text(
                          'Loading background…',
                          style: TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ── Compositor preview ────────────────────────────────────────────────────────

  Widget _buildCompositorPreview() {
    return ColorFiltered(
      colorFilter: _selectedFilter.colorFilter,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Live composited camera + background via CustomPainter
          CustomPaint(
            painter: CompositorPainter(
              cameraFrame: _cameraUiImage,
              mask: (_selectedBg.assetPath.isEmpty || _bgImage == null)
                  ? null
                  : _maskUiImage,
              background: _selectedBg.assetPath.isEmpty ? null : _bgImage,
              isFrontCamera:
                  widget.cameras[_cameraIndex].lensDirection ==
                      CameraLensDirection.front,
              sensorOrientation: widget.cameras[_cameraIndex].sensorOrientation,
            ),
          ),

          // Tint overlay for warm/cool effects
          if (_selectedFilter.tintOpacity > 0)
            Container(
              color: _selectedFilter.tint
                  .withValues(alpha: _selectedFilter.tintOpacity),
            ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'LENS',
                style: GoogleFonts.bebasNeue(
                  fontSize: 26,
                  letterSpacing: 4,
                  color: Colors.white,
                ),
              ),
              GestureDetector(
                onTap: _flipCamera,
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.black45,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white24),
                  ),
                  child: const Icon(
                    Icons.flip_camera_android_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomControls() {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              Colors.black.withValues(alpha: 0.95),
              Colors.black.withValues(alpha: 0.8),
              Colors.transparent,
            ],
            stops: const [0, 0.6, 1],
          ),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 16),
              BackgroundSelector(
                selected: _selectedBg,
                onSelected: _loadBackground,
              ),
              const SizedBox(height: 16),
              LightingFilterSelector(
                selected: _selectedFilter,
                onSelected: (f) => setState(() => _selectedFilter = f),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (_lastSavedPath != null && !_isRecording)
                    GestureDetector(
                      onTap: _saveVideo,
                      child: Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: Colors.white10,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white24),
                        ),
                        child: _isSaving
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.save_alt_rounded,
                                color: Colors.white70,
                                size: 20,
                              ),
                      ),
                    )
                  else
                    const SizedBox(width: 46),

                  const SizedBox(width: 32),

                  RecordButton(
                    isRecording: _isRecording,
                    onTap: _toggleRecording,
                  ),

                  const SizedBox(width: 32),
                  const SizedBox(width: 46),
                ],
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRecordingBadge() {
    return Positioned(
      top: MediaQuery.of(context).padding.top + 56,
      left: 0,
      right: 0,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.black87,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: const Color(0xFFFF2D55).withValues(alpha: 0.6),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: Color(0xFFFF2D55),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'REC  ${_formatDuration(_recordDuration)}',
                style: GoogleFonts.dmMono(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildToast() {
    return Positioned(
      bottom: 200,
      left: 40,
      right: 40,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white12),
        ),
        child: Text(
          _toastMessage!,
          textAlign: TextAlign.center,
          style: GoogleFonts.dmSans(color: Colors.white, fontSize: 14),
        ),
      ),
    );
  }

  // ── Lifecycle ─────────────────────────────────────────────────────────────────

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_cameraController == null) return;
    if (state == AppLifecycleState.inactive) {
      _cameraController!.stopImageStream();
    } else if (state == AppLifecycleState.resumed) {
      _setupController(_cameraIndex);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recordTimer?.cancel();
    _cameraController?.dispose();
    _segmentationService.close();
    _cameraUiImage?.dispose();
    _maskUiImage?.dispose();
    super.dispose();
  }
}
