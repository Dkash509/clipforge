import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/project.dart';

/// Single source of truth for drawing a [TextLayer]. The preview paints it
/// live; the exporter renders it to a PNG that FFmpeg overlays.
class TextRender {
  static TextPainter _painter(TextLayer l, Size canvas,
      {Paint? foreground, List<Shadow>? shadows}) {
    final fontSize = l.size * canvas.height;
    final tp = TextPainter(
      text: TextSpan(
        text: l.text.isEmpty ? ' ' : l.text,
        style: TextStyle(
          fontSize: fontSize,
          height: 1.15,
          fontWeight: l.bold ? FontWeight.w800 : FontWeight.w500,
          fontStyle: l.italic ? FontStyle.italic : FontStyle.normal,
          color: foreground == null ? Color(l.color) : null,
          foreground: foreground,
          shadows: shadows,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    );
    tp.layout(maxWidth: math.max(10, canvas.width * 0.9));
    return tp;
  }

  static double _pad(TextLayer l, Size canvas) =>
      l.size * canvas.height * (l.style == 'neon' ? 1.0 : 0.5);

  /// Axis-aligned bounds on the canvas, including glow/box padding and
  /// rotation, before any animation offset.
  static Rect bounds(TextLayer l, Size canvas) {
    final tp = _painter(l, canvas);
    final pad = _pad(l, canvas);
    final bw = tp.width + pad * 2, bh = tp.height + pad * 2;
    final a = l.rotation * math.pi / 180;
    final c = math.cos(a).abs(), s = math.sin(a).abs();
    return Rect.fromCenter(
      center: Offset(l.x * canvas.width, l.y * canvas.height),
      width: bw * c + bh * s,
      height: bw * s + bh * c,
    );
  }

  static void paint(Canvas canvas, Size size, TextLayer l,
      {double opacity = 1, Offset shift = Offset.zero}) {
    if (opacity <= 0.001) return;
    final fontSize = l.size * size.height;
    final center = Offset(l.x * size.width, l.y * size.height) + shift;
    final accent = Color(l.accent);
    canvas.save();
    if (opacity < 1) {
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    }
    canvas.translate(center.dx, center.dy);
    canvas.rotate(l.rotation * math.pi / 180);

    final fill = _painter(l, size,
        shadows: switch (l.style) {
          'shadow' => [
              Shadow(
                color: Colors.black.withValues(alpha: 0.7),
                blurRadius: fontSize * 0.18,
                offset: Offset(0, fontSize * 0.06),
              )
            ],
          'neon' => [
              Shadow(color: accent, blurRadius: fontSize * 0.2),
              Shadow(color: accent, blurRadius: fontSize * 0.5),
              Shadow(color: accent, blurRadius: fontSize * 0.9),
            ],
          _ => null,
        });
    final topLeft = Offset(-fill.width / 2, -fill.height / 2);

    if (l.style == 'box') {
      final padX = fontSize * 0.35, padY = fontSize * 0.18;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(topLeft.dx - padX, topLeft.dy - padY,
              fill.width + padX * 2, fill.height + padY * 2),
          Radius.circular(fontSize * 0.25),
        ),
        Paint()..color = accent,
      );
    }
    if (l.style == 'outline') {
      _painter(l, size,
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = fontSize * 0.14
                ..strokeJoin = StrokeJoin.round
                ..color = accent)
          .paint(canvas, topLeft);
    }
    fill.paint(canvas, topLeft);

    if (opacity < 1) canvas.restore();
    canvas.restore();
  }

  /// Renders the layer (no animation) cropped to its bounds. Returns the PNG
  /// and where its top-left sits on a [canvas]-sized frame.
  static Future<(Uint8List, Rect)> renderPng(TextLayer l, Size canvas) async {
    final b = bounds(l, canvas).inflate(2);
    final rect = Rect.fromLTRB(b.left.floorToDouble(), b.top.floorToDouble(),
        b.right.ceilToDouble(), b.bottom.ceilToDouble());
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.translate(-rect.left, -rect.top);
    paint(c, canvas, l);
    final img = await rec
        .endRecording()
        .toImage(math.max(1, rect.width.toInt()), math.max(1, rect.height.toInt()));
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return (data!.buffer.asUint8List(), rect);
  }
}
