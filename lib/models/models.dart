import 'package:flutter/material.dart';

// ─── Background Environment Model ───────────────────────────────────────────

class BackgroundEnvironment {
  final String id;
  final String name;
  final String assetPath;
  final String emoji;
  final Color accentColor;

  const BackgroundEnvironment({
    required this.id,
    required this.name,
    required this.assetPath,
    required this.emoji,
    required this.accentColor,
  });
}

// Preset environments (use royalty-free placeholder colors/gradients
// since we can't bundle real images — replace assetPath with actual images)
const List<BackgroundEnvironment> kPresetBackgrounds = [
  BackgroundEnvironment(
    id: 'none',
    name: 'None',
    assetPath: '',
    emoji: '🚫',
    accentColor: Color(0xFF444444),
  ),
  BackgroundEnvironment(
    id: 'studio1',
    name: 'Studio 1',
    assetPath: 'assets/backgrounds/studio1.jpg',
    emoji: '🎬',
    accentColor: Color(0xFF2C3E50),
  ),
  BackgroundEnvironment(
    id: 'studio2',
    name: 'Studio 2',
    assetPath: 'assets/backgrounds/studio2.jpg',
    emoji: '🎥',
    accentColor: Color(0xFF4A4A6A),
  ),
  BackgroundEnvironment(
    id: 'room1',
    name: 'Living Room',
    assetPath: 'assets/backgrounds/room1.jpg',
    emoji: '🛋️',
    accentColor: Color(0xFF8B6F47),
  ),
  BackgroundEnvironment(
    id: 'room2',
    name: 'Home Office',
    assetPath: 'assets/backgrounds/room2.jpg',
    emoji: '🖥️',
    accentColor: Color(0xFF4A6FA5),
  ),
  BackgroundEnvironment(
    id: 'room3',
    name: 'Bedroom',
    assetPath: 'assets/backgrounds/room3.jpg',
    emoji: '🛏️',
    accentColor: Color(0xFF6B4C8A),
  ),
  BackgroundEnvironment(
    id: 'room4',
    name: 'Kitchen',
    assetPath: 'assets/backgrounds/room4.jpg',
    emoji: '🍳',
    accentColor: Color(0xFF5C8A4C),
  ),
  BackgroundEnvironment(
    id: 'room5',
    name: 'Library',
    assetPath: 'assets/backgrounds/room5.jpg',
    emoji: '📚',
    accentColor: Color(0xFF7A5230),
  ),
];

// ─── Lighting Filter Model ────────────────────────────────────────────────────

class LightingFilter {
  final String id;
  final String name;
  final String emoji;
  final double brightness;    // -1.0 to 1.0
  final double contrast;      // 0.5 to 2.0
  final double saturation;    // 0.0 to 2.0
  final Color tint;           // overlay color
  final double tintOpacity;   // 0.0 to 0.4

  const LightingFilter({
    required this.id,
    required this.name,
    required this.emoji,
    this.brightness = 0.0,
    this.contrast = 1.0,
    this.saturation = 1.0,
    this.tint = Colors.transparent,
    this.tintOpacity = 0.0,
  });

  ColorFilter get colorFilter {
    // Build matrix: [R, 0, 0, 0, b,  0, G, 0, 0, b,  0, 0, B, 0, b,  0, 0, 0, 1, 0]
    final b = brightness * 0.5;
    final c = contrast;
    final s = saturation;

    // Saturation matrix
    final sr = (1 - s) * 0.3086;
    final sg = (1 - s) * 0.6094;
    final sb = (1 - s) * 0.0820;

    return ColorFilter.matrix([
      c * (sr + s), c * sg,       c * sb,       0, b * 255,
      c * sr,       c * (sg + s), c * sb,       0, b * 255,
      c * sr,       c * sg,       c * (sb + s), 0, b * 255,
      0,            0,            0,            1, 0,
    ]);
  }
}

const List<LightingFilter> kLightingFilters = [
  LightingFilter(
    id: 'natural',
    name: 'Natural',
    emoji: '☀️',
    brightness: 0.0,
    contrast: 1.0,
    saturation: 1.0,
  ),
  LightingFilter(
    id: 'bright',
    name: 'Bright',
    emoji: '✨',
    brightness: 0.15,
    contrast: 1.05,
    saturation: 1.1,
  ),
  LightingFilter(
    id: 'warm',
    name: 'Warm',
    emoji: '🔥',
    brightness: 0.05,
    contrast: 1.0,
    saturation: 1.2,
    tint: Color(0xFFFF6B00),
    tintOpacity: 0.12,
  ),
  LightingFilter(
    id: 'cool',
    name: 'Cool',
    emoji: '🧊',
    brightness: 0.0,
    contrast: 1.05,
    saturation: 0.9,
    tint: Color(0xFF0055FF),
    tintOpacity: 0.1,
  ),
  LightingFilter(
    id: 'dramatic',
    name: 'Dramatic',
    emoji: '🎬',
    brightness: -0.05,
    contrast: 1.4,
    saturation: 0.85,
  ),
  LightingFilter(
    id: 'soft',
    name: 'Soft',
    emoji: '🌸',
    brightness: 0.1,
    contrast: 0.85,
    saturation: 0.9,
    tint: Color(0xFFFFCCDD),
    tintOpacity: 0.08,
  ),
  LightingFilter(
    id: 'noir',
    name: 'Noir',
    emoji: '🎭',
    brightness: -0.1,
    contrast: 1.3,
    saturation: 0.0,
  ),
  LightingFilter(
    id: 'golden',
    name: 'Golden',
    emoji: '🌅',
    brightness: 0.08,
    contrast: 1.1,
    saturation: 1.3,
    tint: Color(0xFFFFAA00),
    tintOpacity: 0.15,
  ),
];
