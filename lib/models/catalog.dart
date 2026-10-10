import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'project.dart';

// ---------------------------------------------------------------------------
// Canvas
// ---------------------------------------------------------------------------

class RatioPreset {
  final String id;
  final String label;
  final int w, h;
  const RatioPreset(this.id, this.label, this.w, this.h);
  double get value => w / h;
}

const ratios = [
  RatioPreset('9:16', 'TikTok / Reels', 9, 16),
  RatioPreset('16:9', 'YouTube', 16, 9),
  RatioPreset('1:1', 'Square', 1, 1),
  RatioPreset('4:5', 'Instagram', 4, 5),
  RatioPreset('3:4', 'Portrait', 3, 4),
  RatioPreset('4:3', 'Classic', 4, 3),
];

RatioPreset ratioById(String id) =>
    ratios.firstWhere((r) => r.id == id, orElse: () => ratios.first);

/// Output size for a ratio where the short side equals [shortSide].
(int, int) outputSize(String ratioId, int shortSide) {
  final r = ratioById(ratioId);
  int even(double v) => (v / 2).round() * 2;
  if (r.w >= r.h) {
    return (even(shortSide * r.w / r.h), even(shortSide.toDouble()));
  }
  return (even(shortSide.toDouble()), even(shortSide * r.h / r.w));
}

const backgrounds = ['blur', 'black', 'white', '#1E1E2E', '#FF4081', '#7C4DFF'];

Color? backgroundColor(String bg) {
  switch (bg) {
    case 'blur':
      return null;
    case 'black':
      return Colors.black;
    case 'white':
      return Colors.white;
  }
  if (bg.startsWith('#') && bg.length == 7) {
    return Color(int.parse('FF${bg.substring(1)}', radix: 16));
  }
  return Colors.black;
}

String backgroundFfmpegColor(String bg) {
  switch (bg) {
    case 'white':
      return 'white';
    case 'black':
    case 'blur':
      return 'black';
  }
  return bg.startsWith('#') ? '0x${bg.substring(1)}' : 'black';
}

// ---------------------------------------------------------------------------
// Colour matrices. 4x5 row-major, offsets in 0..255 (Flutter's convention).
// The same matrix drives ColorFilter.matrix in the preview and
// colorchannelmixer in the export, so filters look identical in both.
// ---------------------------------------------------------------------------

typedef Matrix = List<double>;

const Matrix identityMatrix = [
  1, 0, 0, 0, 0, //
  0, 1, 0, 0, 0, //
  0, 0, 1, 0, 0, //
  0, 0, 0, 1, 0, //
];

/// a ∘ b : apply [b] first, then [a].
Matrix multiply(Matrix a, Matrix b) {
  final out = List<double>.filled(20, 0);
  for (var r = 0; r < 4; r++) {
    for (var c = 0; c < 5; c++) {
      var v = 0.0;
      for (var k = 0; k < 4; k++) {
        v += a[r * 5 + k] * b[k * 5 + c];
      }
      if (c == 4) v += a[r * 5 + 4];
      out[r * 5 + c] = v;
    }
  }
  return out;
}

Matrix lerpMatrix(Matrix a, Matrix b, double t) =>
    List.generate(20, (i) => a[i] + (b[i] - a[i]) * t);

Matrix saturationMatrix(double s) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
  return [
    sr + s, sg, sb, 0, 0, //
    sr, sg + s, sb, 0, 0, //
    sr, sg, sb + s, 0, 0, //
    0, 0, 0, 1, 0, //
  ];
}

Matrix contrastMatrix(double c) {
  final o = 128 * (1 - c);
  return [
    c, 0, 0, 0, o, //
    0, c, 0, 0, o, //
    0, 0, c, 0, o, //
    0, 0, 0, 1, 0, //
  ];
}

Matrix channelMatrix(
        {double r = 1,
        double g = 1,
        double b = 1,
        double ro = 0,
        double go = 0,
        double bo = 0}) =>
    [
      r, 0, 0, 0, ro, //
      0, g, 0, 0, go, //
      0, 0, b, 0, bo, //
      0, 0, 0, 1, 0, //
    ];

Matrix chain(List<Matrix> ms) {
  var out = identityMatrix;
  for (final m in ms) {
    out = multiply(m, out);
  }
  return out;
}

const Matrix _sepia = [
  0.393, 0.769, 0.189, 0, 0, //
  0.349, 0.686, 0.168, 0, 0, //
  0.272, 0.534, 0.131, 0, 0, //
  0, 0, 0, 1, 0, //
];

class FilterPreset {
  final String id;
  final String name;
  final Matrix matrix;
  const FilterPreset(this.id, this.name, this.matrix);
}

final filters = <FilterPreset>[
  const FilterPreset('none', 'Original', identityMatrix),
  FilterPreset('vivid', 'Vivid',
      chain([saturationMatrix(1.45), contrastMatrix(1.08)])),
  FilterPreset('pop', 'Pop', chain([saturationMatrix(1.7), contrastMatrix(1.2)])),
  FilterPreset('warm', 'Warm',
      channelMatrix(r: 1.08, g: 1.02, b: 0.88, ro: 12, go: 4, bo: -6)),
  FilterPreset('golden', 'Golden',
      chain([channelMatrix(r: 1.1, g: 1.04, b: 0.8, ro: 18, go: 8), saturationMatrix(1.1)])),
  FilterPreset('cool', 'Cool',
      channelMatrix(r: 0.9, g: 1.0, b: 1.12, ro: -6, go: 2, bo: 14)),
  FilterPreset('cinema', 'Cinema',
      chain([saturationMatrix(0.85), contrastMatrix(1.18), channelMatrix(r: 1.04, b: 0.96, ro: -4, go: 2, bo: 10)])),
  FilterPreset('fade', 'Faded',
      chain([saturationMatrix(0.75), contrastMatrix(0.82), channelMatrix(ro: 18, go: 18, bo: 22)])),
  FilterPreset('dream', 'Dreamy',
      chain([contrastMatrix(0.9), channelMatrix(ro: 22, go: 10, bo: 26), saturationMatrix(1.1)])),
  FilterPreset('cyber', 'Cyber',
      chain([channelMatrix(r: 0.95, g: 0.8, b: 1.25, ro: 20, bo: 25), contrastMatrix(1.15), saturationMatrix(1.3)])),
  FilterPreset('mono', 'B&W', saturationMatrix(0)),
  FilterPreset('noir', 'Noir', chain([saturationMatrix(0), contrastMatrix(1.4)])),
  const FilterPreset('sepia', 'Sepia', _sepia),
  FilterPreset('vintage', 'Vintage',
      chain([lerpMatrix(identityMatrix, _sepia, 0.55), contrastMatrix(0.9), channelMatrix(ro: 14, go: 8)])),
  const FilterPreset('invert', 'Invert', [
    -1, 0, 0, 0, 255, //
    0, -1, 0, 0, 255, //
    0, 0, -1, 0, 255, //
    0, 0, 0, 1, 0, //
  ]),
];

FilterPreset filterById(String id) =>
    filters.firstWhere((f) => f.id == id, orElse: () => filters.first);

/// Full colour pipeline for a clip: filter (at strength) then adjustments.
Matrix clipMatrix(MediaClip c) {
  final f = lerpMatrix(identityMatrix, filterById(c.filter).matrix,
      c.filterStrength.clamp(0.0, 1.0));
  final adjust = chain([
    channelMatrix(ro: c.brightness * 60, go: c.brightness * 60, bo: c.brightness * 60),
    contrastMatrix(1 + c.contrast * 0.6),
    saturationMatrix(1 + c.saturation),
    channelMatrix(ro: c.warmth * 25, go: c.warmth * 6, bo: -c.warmth * 25),
  ]);
  return multiply(adjust, f);
}

bool isIdentity(Matrix m) {
  for (var i = 0; i < 20; i++) {
    if ((m[i] - identityMatrix[i]).abs() > 1e-4) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------
// Transitions (names are FFmpeg xfade transition ids)
// ---------------------------------------------------------------------------

class TransitionPreset {
  final String id;
  final String name;
  final IconData icon;
  const TransitionPreset(this.id, this.name, this.icon);
}

const transitions = [
  TransitionPreset('none', 'None', Icons.block),
  TransitionPreset('fade', 'Mix', Icons.gradient),
  TransitionPreset('fadeblack', 'Black', Icons.brightness_2),
  TransitionPreset('fadewhite', 'Flash', Icons.flash_on),
  TransitionPreset('dissolve', 'Dissolve', Icons.grain),
  TransitionPreset('slideleft', 'Push ←', Icons.arrow_back),
  TransitionPreset('slideright', 'Push →', Icons.arrow_forward),
  TransitionPreset('slideup', 'Push ↑', Icons.arrow_upward),
  TransitionPreset('slidedown', 'Push ↓', Icons.arrow_downward),
  TransitionPreset('wipeleft', 'Wipe ←', Icons.west),
  TransitionPreset('wiperight', 'Wipe →', Icons.east),
  TransitionPreset('circleopen', 'Circle', Icons.radio_button_unchecked),
  TransitionPreset('circleclose', 'Iris', Icons.adjust),
  TransitionPreset('zoomin', 'Zoom', Icons.zoom_in),
  TransitionPreset('hblur', 'Blur', Icons.blur_on),
  TransitionPreset('pixelize', 'Pixel', Icons.apps),
  TransitionPreset('radial', 'Clock', Icons.timelapse),
  TransitionPreset('squeezeh', 'Squeeze', Icons.unfold_less),
];

TransitionPreset transitionById(String id) =>
    transitions.firstWhere((t) => t.id == id, orElse: () => transitions.first);

// ---------------------------------------------------------------------------
// Effects (Blurrr / Funimate style)
// ---------------------------------------------------------------------------

class EffectPreset {
  final String id;
  final String name;
  final IconData icon;
  final String hint;
  const EffectPreset(this.id, this.name, this.icon, this.hint);
}

const effects = [
  EffectPreset('none', 'None', Icons.block, ''),
  EffectPreset('shake', 'Shake', Icons.vibration, 'Camera shake'),
  EffectPreset('beatzoom', 'Beat Zoom', Icons.center_focus_strong,
      'Punch-in zoom on every beat'),
  EffectPreset('flash', 'Beat Flash', Icons.flash_on, 'White flash on beats'),
  EffectPreset('rgbsplit', 'RGB Split', Icons.filter_tilt_shift,
      'Chromatic aberration'),
  EffectPreset('glitch', 'Glitch', Icons.broken_image, 'Digital glitch jumps'),
  EffectPreset('motionblur', 'Motion Blur', Icons.blur_linear,
      'Smooth velocity-style blur'),
  EffectPreset('vignette', 'Vignette', Icons.vignette, 'Dark edges'),
  EffectPreset('retro', 'VHS', Icons.videocam, 'Grain + colour bleed'),
];

EffectPreset effectById(String id) =>
    effects.firstWhere((e) => e.id == id, orElse: () => effects.first);

/// Pulse envelope used by beat effects: 1 at a beat, decaying to 0.
/// [beats] are clip-local times; when empty a 120 BPM grid is used.
double beatPulse(double t, List<double> beats, {double decay = 8}) {
  if (beats.isEmpty) {
    return math.exp(-(t % 0.5) * decay);
  }
  var v = 0.0;
  for (final b in beats) {
    if (t >= b) {
      final e = math.exp(-(t - b) * decay);
      if (e > v) v = e;
    }
  }
  return v;
}

// ---------------------------------------------------------------------------
// Text
// ---------------------------------------------------------------------------

const textStyles = ['plain', 'shadow', 'outline', 'box', 'neon'];
const textAnimations = ['none', 'fade', 'rise', 'slide', 'bounce'];
const textAnimationNames = {
  'none': 'None',
  'fade': 'Fade',
  'rise': 'Rise',
  'slide': 'Slide in',
  'bounce': 'Bounce',
};

const palette = [
  0xFFFFFFFF,
  0xFF000000,
  0xFFFF4081,
  0xFFFFEB3B,
  0xFF00E5FF,
  0xFF76FF03,
  0xFFFF9100,
  0xFF7C4DFF,
  0xFFFF1744,
  0xFF1DE9B6,
];

const stickers = ['🔥', '😂', '❤️', '✨', '💯', '😎', '🎉', '👀', '⭐', '💥', '🌈', '👑'];

/// Animation state of a text layer at [local] seconds after it appears.
/// Shared by preview and export so they match.
class TextAnimState {
  final double opacity;
  final double dx; // fraction of canvas width
  final double dy; // fraction of canvas height
  const TextAnimState(this.opacity, this.dx, this.dy);
}

const textAnimIn = 0.4;

TextAnimState textAnimAt(TextLayer l, double local) {
  final dur = l.duration;
  final pin = (local / textAnimIn).clamp(0.0, 1.0);
  final pout = ((dur - local) / textAnimIn).clamp(0.0, 1.0);
  final inv = (1 - pin);
  switch (l.animation) {
    case 'fade':
      return TextAnimState(pin < pout ? pin : pout, 0, 0);
    case 'rise':
      return TextAnimState(pin < pout ? pin : pout, 0, 0.12 * inv * inv);
    case 'slide':
      return TextAnimState(pout, 0.4 * inv * inv, 0);
    case 'bounce':
      final s = (local * 3.0) % 1.0; // three bounces per second
      return TextAnimState(1, 0, -0.025 * (4 * s * (1 - s)));
    default:
      return const TextAnimState(1, 0, 0);
  }
}
