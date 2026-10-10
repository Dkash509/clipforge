import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../models/catalog.dart';
import '../models/project.dart';
import '../render/text_render.dart';
import 'editor_controller.dart';

/// Live preview. Mirrors the export pipeline: background → media → colour
/// matrix → keyframe camera → effect → transition → text.
class PreviewCanvas extends StatefulWidget {
  const PreviewCanvas({super.key, required this.ctl, this.onEditText});

  final EditorController ctl;
  final void Function(TextLayer layer)? onEditText;

  @override
  State<PreviewCanvas> createState() => _PreviewCanvasState();
}

class _PreviewCanvasState extends State<PreviewCanvas> {
  double _lastScale = 1;
  double _lastRotation = 0;
  TextLayer? _dragging;

  EditorController get ctl => widget.ctl;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([ctl, ctl.time]),
      builder: (context, _) {
        final ratio = ratioById(ctl.project.ratio);
        return Center(
          child: AspectRatio(
            aspectRatio: ratio.value,
            child: LayoutBuilder(builder: (context, cons) {
              final size = cons.biggest;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => _onTap(d.localPosition, size),
                onScaleStart: (d) => _onScaleStart(d.localFocalPoint, size),
                onScaleUpdate: (d) => _onScaleUpdate(d, size),
                onScaleEnd: (_) => _dragging = null,
                child: ClipRect(child: _frame(ctl.time.value, size)),
              );
            }),
          ),
        );
      },
    );
  }

  // -- Gestures (move / pinch / rotate the selected text) --------------------

  TextLayer? _hitText(Offset pos, Size size) {
    final t = ctl.time.value;
    for (final l in ctl.project.texts.reversed) {
      if (t < l.start || t >= l.end) continue;
      final a = textAnimAt(l, t - l.start);
      final r = TextRender.bounds(l, size)
          .shift(Offset(a.dx * size.width, a.dy * size.height));
      if (r.contains(pos)) return l;
    }
    return null;
  }

  void _onTap(Offset pos, Size size) {
    final hit = _hitText(pos, size);
    if (hit != null) {
      if (ctl.selectedText?.id == hit.id) {
        widget.onEditText?.call(hit);
      } else {
        ctl.select(Selection(SelKind.text, hit.id));
      }
      return;
    }
    ctl.togglePlay();
  }

  void _onScaleStart(Offset focal, Size size) {
    final hit = _hitText(focal, size);
    final sel = ctl.selectedText;
    final target = hit ?? sel;
    final t = ctl.time.value;
    if (target == null || t < target.start || t >= target.end) return;
    if (ctl.playing) ctl.pause();
    ctl.checkpoint();
    if (hit != null && sel?.id != hit.id) {
      ctl.select(Selection(SelKind.text, hit.id));
    }
    _dragging = target;
    _lastScale = 1;
    _lastRotation = 0;
  }

  void _onScaleUpdate(ScaleUpdateDetails d, Size size) {
    final l = _dragging;
    if (l == null) return;
    ctl.mutate(() {
      l.x = (l.x + d.focalPointDelta.dx / size.width).clamp(-0.2, 1.2);
      l.y = (l.y + d.focalPointDelta.dy / size.height).clamp(-0.2, 1.2);
      if (d.pointerCount > 1) {
        l.size = (l.size * d.scale / _lastScale).clamp(0.015, 0.4);
        l.rotation += (d.rotation - _lastRotation) * 180 / math.pi;
      }
    }, snapshot: false);
    _lastScale = d.scale;
    _lastRotation = d.rotation;
  }

  // -- Frame composition ------------------------------------------------------

  Widget _frame(double t, Size size) {
    final pr = ctl.project;
    final children = <Widget>[
      ColoredBox(color: backgroundColor(pr.background) ?? Colors.black),
    ];
    if (pr.clips.isNotEmpty) {
      final s = pr.clipStarts();
      var a = 0;
      for (var i = 0; i < s.length; i++) {
        if (t >= s[i]) a = i;
      }
      int? b;
      var p = 0.0;
      if (a > 0) {
        final td = pr.transitionAfter(a - 1);
        if (td > 0 && t < s[a] + td) {
          b = a;
          a = a - 1;
          p = ((t - s[b]) / td).clamp(0.0, 1.0);
        }
      }
      final ca = pr.clips[a];
      final layerA = _clipLayer(ca, (t - s[a]).clamp(0.0, ca.duration), size, s[a]);
      if (b != null) {
        final cb = pr.clips[b];
        final layerB =
            _clipLayer(cb, (t - s[b]).clamp(0.0, cb.duration), size, s[b]);
        children.add(_transition(ca.transition, layerA, layerB, p, size));
      } else {
        children.add(layerA);
      }
    } else {
      children.add(const Center(
        child: Text('Add videos or photos to start',
            style: TextStyle(color: Colors.white54)),
      ));
    }
    final selected = ctl.selectedText?.id;
    for (final l in pr.texts) {
      if (t < l.start || t >= l.end) continue;
      children.add(CustomPaint(
        size: size,
        painter: _TextLayerPainter(l, textAnimAt(l, t - l.start), l.id == selected),
      ));
    }
    return Stack(fit: StackFit.expand, children: children);
  }

  Widget _media(MediaClip c, double local, BoxFit fit, Size size) {
    if (!c.isVideo) {
      return Image.file(File(c.path),
          fit: fit,
          width: size.width,
          height: size.height,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium);
    }
    final v = ctl.videoFor(c.id);
    if (v == null) {
      if (c.thumbs.isEmpty) return const SizedBox.expand();
      final src = c.trimStart + local * c.speed;
      final idx = (src / c.thumbStep).floor().clamp(0, c.thumbs.length - 1);
      return Image.file(File(c.thumbs[idx]),
          fit: fit, width: size.width, height: size.height, gaplessPlayback: true);
    }
    final vs = v.value.size;
    return FittedBox(
      fit: fit,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: math.max(1, vs.width),
        height: math.max(1, vs.height),
        child: VideoPlayer(v),
      ),
    );
  }

  Widget _clipLayer(MediaClip c, double local, Size size, double clipStart) {
    final pr = ctl.project;
    final w = size.width, h = size.height;
    final beats = (pr.music?.timelineBeats(pr.duration) ?? const <double>[])
        .map((b) => b - clipStart)
        .toList();
    final bg = backgroundColor(pr.background);
    Widget frame = Stack(fit: StackFit.expand, children: [
      if (bg == null)
        ImageFiltered(
          imageFilter: ui.ImageFilter.blur(
              sigmaX: w * 0.028, sigmaY: w * 0.028, tileMode: TileMode.clamp),
          child: _media(c, local, BoxFit.cover, size),
        )
      else
        ColoredBox(color: bg),
      _media(c, local, BoxFit.contain, size),
    ]);

    final m = clipMatrix(c);
    if (!isIdentity(m)) {
      frame = ColorFiltered(colorFilter: ColorFilter.matrix(_clamp(m)), child: frame);
    }

    final kfs = [...c.keyframes]..sort((x, y) => x.time.compareTo(y.time));
    final ms = motionAt(kfs, local);
    var zoom = ms.zoom;
    if (c.effect == 'beatzoom') zoom *= 1 + 0.12 * beatPulse(local, beats);
    zoom = math.max(1, zoom);
    if (zoom != 1 || ms.rotation != 0) {
      final mat = Matrix4.rotationZ(ms.rotation * math.pi / 180)
        ..multiply(Matrix4.translationValues(
            -ms.x * w * (zoom - 1) / 2, -ms.y * h * (zoom - 1) / 2, 0))
        ..multiply(Matrix4.diagonal3Values(zoom, zoom, 1));
      frame = Transform(alignment: Alignment.center, transform: mat, child: frame);
    }

    return _effect(c.effect, frame, local, beats, size);
  }

  List<double> _clamp(Matrix m) => List.generate(20, (i) {
        final v = m[i];
        return i % 5 == 4 ? v.clamp(-510.0, 510.0) : v.clamp(-2.0, 2.0);
      });

  Widget _effect(String id, Widget frame, double t, List<double> beats, Size size) {
    final w = size.width, h = size.height;
    Widget chroma(Widget f, double shift) => Stack(fit: StackFit.expand, children: [
          f,
          Opacity(
            opacity: 0.35,
            child: Transform.translate(
              offset: Offset(-shift, 0),
              child: ColorFiltered(
                  colorFilter: const ColorFilter.matrix(
                      [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0]),
                  child: f),
            ),
          ),
          Opacity(
            opacity: 0.35,
            child: Transform.translate(
              offset: Offset(shift, 0),
              child: ColorFiltered(
                  colorFilter: const ColorFilter.matrix(
                      [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]),
                  child: f),
            ),
          ),
        ]);
    switch (id) {
      case 'shake':
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.translationValues(
              -0.0556 * w * math.sin(t * 37), -0.0556 * h * math.cos(t * 29), 0)
            ..multiply(Matrix4.diagonal3Values(1 / 0.9, 1 / 0.9, 1)),
          child: frame,
        );
      case 'glitch':
        final gx = math.sin(t * 11) > 0.7 ? math.sin(t * 97) : 0.0;
        final gy = math.sin(t * 7) > 0.8 ? math.cos(t * 53) : 0.0;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.translationValues(
              -0.0319 * w * gx, -0.0319 * h * gy, 0)
            ..multiply(Matrix4.diagonal3Values(1 / 0.94, 1 / 0.94, 1)),
          child: chroma(frame, w * 0.016),
        );
      case 'flash':
        return Stack(fit: StackFit.expand, children: [
          frame,
          IgnorePointer(
            child: ColoredBox(
                color: Colors.white
                    .withValues(alpha: 0.7 * beatPulse(t, beats, decay: 10))),
          ),
        ]);
      case 'rgbsplit':
        return chroma(frame, w * 0.008);
      case 'motionblur':
        return ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: w * 0.006, sigmaY: 0.001),
          child: frame,
        );
      case 'vignette':
        return Stack(fit: StackFit.expand, children: [frame, const _Vignette()]);
      case 'retro':
        return ColorFiltered(
          colorFilter: ColorFilter.matrix(
              multiply(contrastMatrix(1.05), saturationMatrix(0.85))),
          child: chroma(frame, w * 0.008),
        );
    }
    return frame;
  }

  Widget _transition(String type, Widget a, Widget b, double p, Size size) {
    final w = size.width, h = size.height;
    Widget stack(List<Widget> c) => Stack(fit: StackFit.expand, children: c);
    final center = Offset(w / 2, h / 2);
    final diag = math.sqrt(w * w + h * h);
    switch (type) {
      case 'fadeblack':
      case 'fadewhite':
        final col = type == 'fadeblack' ? Colors.black : Colors.white;
        return p < 0.5
            ? stack([a, ColoredBox(color: col.withValues(alpha: p * 2))])
            : stack([b, ColoredBox(color: col.withValues(alpha: (1 - p) * 2))]);
      case 'slideleft':
        return stack([
          Transform.translate(offset: Offset(-p * w, 0), child: a),
          Transform.translate(offset: Offset((1 - p) * w, 0), child: b),
        ]);
      case 'slideright':
        return stack([
          Transform.translate(offset: Offset(p * w, 0), child: a),
          Transform.translate(offset: Offset(-(1 - p) * w, 0), child: b),
        ]);
      case 'slideup':
        return stack([
          Transform.translate(offset: Offset(0, -p * h), child: a),
          Transform.translate(offset: Offset(0, (1 - p) * h), child: b),
        ]);
      case 'slidedown':
        return stack([
          Transform.translate(offset: Offset(0, p * h), child: a),
          Transform.translate(offset: Offset(0, -(1 - p) * h), child: b),
        ]);
      case 'wipeleft':
        return stack([
          a,
          ClipRect(clipper: _RectClip(Rect.fromLTWH((1 - p) * w, 0, p * w, h)), child: b),
        ]);
      case 'wiperight':
        return stack([
          a,
          ClipRect(clipper: _RectClip(Rect.fromLTWH(0, 0, p * w, h)), child: b),
        ]);
      case 'circleopen':
        return stack([a, ClipOval(clipper: _CircleClip(center, p * diag / 2), child: b)]);
      case 'circleclose':
        return stack([b, ClipOval(clipper: _CircleClip(center, (1 - p) * diag / 2), child: a)]);
      case 'zoomin':
        return stack([
          b,
          Opacity(opacity: 1 - p, child: Transform.scale(scale: 1 + p, child: a)),
        ]);
      case 'squeezeh':
        return stack([b, Transform.scale(scaleY: math.max(0.001, 1 - p), child: a)]);
      case 'hblur':
        return ImageFiltered(
          imageFilter: ui.ImageFilter.blur(
              sigmaX: math.sin(p * math.pi) * w * 0.04 + 0.001, sigmaY: 0.001),
          child: stack([a, Opacity(opacity: p, child: b)]),
        );
    }
    return stack([a, Opacity(opacity: p, child: b)]);
  }
}

class _TextLayerPainter extends CustomPainter {
  _TextLayerPainter(this.layer, this.anim, this.selected);

  final TextLayer layer;
  final TextAnimState anim;
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    final shift = Offset(anim.dx * size.width, anim.dy * size.height);
    TextRender.paint(canvas, size, layer, opacity: anim.opacity, shift: shift);
    if (selected) {
      final r = TextRender.bounds(layer, size).shift(shift);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white;
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(4)), paint);
      final dot = Paint()..color = Colors.white;
      for (final c in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
        canvas.drawCircle(c, 4, dot);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class _Vignette extends StatelessWidget {
  const _Vignette();

  @override
  Widget build(BuildContext context) => const IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              radius: 0.9,
              colors: [Colors.transparent, Color(0xB3000000)],
              stops: [0.55, 1.0],
            ),
          ),
        ),
      );
}

class _RectClip extends CustomClipper<Rect> {
  _RectClip(this.rect);
  final Rect rect;
  @override
  Rect getClip(Size size) => rect;
  @override
  bool shouldReclip(_RectClip old) => old.rect != rect;
}

class _CircleClip extends CustomClipper<Rect> {
  _CircleClip(this.center, this.radius);
  final Offset center;
  final double radius;
  @override
  Rect getClip(Size size) => Rect.fromCircle(center: center, radius: math.max(0.01, radius));
  @override
  bool shouldReclip(_CircleClip old) => old.radius != radius || old.center != center;
}
