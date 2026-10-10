import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/catalog.dart';
import '../models/project.dart';
import 'editor_controller.dart';

const _rulerH = 22.0;
const _videoH = 54.0;
const _laneH = 26.0;
const _musicH = 30.0;
const _gap = 8.0;

String formatTime(double s, {bool tenths = false}) {
  final m = s ~/ 60;
  final sec = s - m * 60;
  return tenths
      ? '${m.toString().padLeft(2, '0')}:${sec.toStringAsFixed(1).padLeft(4, '0')}'
      : '${m.toString().padLeft(2, '0')}:${sec.floor().toString().padLeft(2, '0')}';
}

/// Height the timeline needs for the current project.
double timelineHeight(Project p) =>
    _rulerH + _gap + _videoH + _gap + _textLanes(p.texts).$2 * _laneH + _gap + _musicH + _gap;

(Map<String, int>, int) _textLanes(List<TextLayer> texts) {
  final sorted = [...texts]..sort((a, b) => a.start.compareTo(b.start));
  final ends = <double>[];
  final out = <String, int>{};
  for (final t in sorted) {
    var lane = ends.indexWhere((e) => e <= t.start + 1e-3);
    if (lane < 0) {
      if (ends.length < 3) {
        ends.add(t.end);
        lane = ends.length - 1;
      } else {
        lane = 2;
        ends[2] = math.max(ends[2], t.end);
      }
    } else {
      ends[lane] = t.end;
    }
    out[t.id] = lane;
  }
  return (out, math.max(1, ends.length));
}

class TimelineView extends StatefulWidget {
  const TimelineView({
    super.key,
    required this.ctl,
    required this.onTransitionTap,
    required this.onAddMedia,
    required this.onAddMusic,
  });

  final EditorController ctl;
  final void Function(int index) onTransitionTap;
  final VoidCallback onAddMedia;
  final VoidCallback onAddMusic;

  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _TimelineViewState extends State<TimelineView> {
  final _scroll = ScrollController();
  double _pps = 60; // pixels per second
  bool _user = false;
  final Map<int, Offset> _pointers = {};
  double? _pinchStartDist;
  double _pinchStartPps = 60;
  double _pinchTime = 0;

  EditorController get ctl => widget.ctl;

  @override
  void initState() {
    super.initState();
    ctl.time.addListener(_follow);
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
  }

  @override
  void dispose() {
    ctl.time.removeListener(_follow);
    _scroll.dispose();
    super.dispose();
  }

  void _follow() {
    if (_user || !_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    final v = (ctl.time.value * _pps).clamp(0.0, max);
    if ((_scroll.offset - v).abs() > 0.5) _scroll.jumpTo(v);
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || _pinchStartDist != null) return false;
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _user = true;
      ctl.pause();
    } else if (n is ScrollUpdateNotification && _user) {
      ctl.seek(_scroll.offset / _pps);
    } else if (n is ScrollEndNotification && _user) {
      _user = false;
    }
    return false;
  }

  void _setZoom(double pps, double anchorTime) {
    setState(() => _pps = pps.clamp(12.0, 400.0));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo((anchorTime * _pps).clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  double _pinchDist() {
    final p = _pointers.values.toList();
    return (p[0] - p[1]).distance;
  }

  void _onPointerDown(PointerDownEvent e) {
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length == 2) {
      _pinchStartDist = _pinchDist();
      _pinchStartPps = _pps;
      _pinchTime = ctl.time.value;
      _user = false;
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.localPosition;
    final start = _pinchStartDist;
    if (_pointers.length == 2 && start != null && start > 10) {
      _setZoom(_pinchStartPps * _pinchDist() / start, _pinchTime);
    }
  }

  void _onPointerUp(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.length < 2) _pinchStartDist = null;
  }

  void _onPointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    final ctrl = HardwareKeyboard.instance.isControlPressed;
    if (ctrl) {
      _setZoom(_pps * (e.scrollDelta.dy > 0 ? 0.85 : 1.18), ctl.time.value);
    } else {
      final d = e.scrollDelta.dy.abs() > e.scrollDelta.dx.abs()
          ? e.scrollDelta.dy
          : e.scrollDelta.dx;
      ctl.seek(ctl.time.value + d / _pps);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, cons) {
      final half = cons.maxWidth / 2;
      return ListenableBuilder(
        listenable: ctl,
        builder: (context, _) {
          final pr = ctl.project;
          final contentW = math.max(pr.duration, 0.0) * _pps;
          final (lanes, laneCount) = _textLanes(pr.texts);
          final height = timelineHeight(pr);
          final videoTop = _rulerH + _gap;
          final textTop = videoTop + _videoH + _gap;
          final musicTop = textTop + laneCount * _laneH + _gap;
          final starts = pr.clipStarts();
          final sel = ctl.selection;

          final children = <Widget>[
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => ctl.select(null),
              ),
            ),
            Positioned(
              left: half,
              top: 0,
              width: contentW + half,
              height: _rulerH,
              child: CustomPaint(painter: _RulerPainter(_pps, pr.duration)),
            ),
          ];

          for (var i = 0; i < pr.clips.length; i++) {
            final c = pr.clips[i];
            children.add(_clipTile(c, half + starts[i] * _pps, c.duration * _pps,
                videoTop, sel?.kind == SelKind.clip && sel!.id == c.id));
          }
          for (var i = 0; i < pr.clips.length - 1; i++) {
            final td = pr.transitionAfter(i);
            final x = half + starts[i + 1] * _pps + td * _pps / 2;
            children.add(Positioned(
              left: x - 12,
              top: videoTop + _videoH / 2 - 12,
              width: 24,
              height: 24,
              child: _TransitionButton(
                active: pr.clips[i].transition != 'none',
                icon: transitionById(pr.clips[i].transition).icon,
                onTap: () => widget.onTransitionTap(i),
              ),
            ));
          }
          children.add(Positioned(
            left: half + pr.videoDuration * _pps + 10,
            top: videoTop + 5,
            width: 44,
            height: 44,
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: widget.onAddMedia,
                child: const Icon(Icons.add, color: Colors.black),
              ),
            ),
          ));

          for (final t in pr.texts) {
            children.add(_textBar(t, half, textTop + lanes[t.id]! * _laneH,
                sel?.kind == SelKind.text && sel!.id == t.id));
          }

          final m = pr.music;
          if (m != null) {
            children.add(_musicBar(m, half, musicTop, pr.duration, ctl.musicSelected));
          } else {
            children.add(Positioned(
              left: half,
              top: musicTop,
              height: _musicH - 4,
              child: _DashedButton(
                  icon: Icons.music_note, label: 'Add music', onTap: widget.onAddMusic),
            ));
          }

          return Listener(
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerUp,
            onPointerSignal: _onPointerSignal,
            child: SizedBox(
              height: height,
              child: Stack(children: [
                NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    physics: const ClampingScrollPhysics(),
                    child: SizedBox(
                      width: contentW + cons.maxWidth,
                      height: height,
                      child: Stack(clipBehavior: Clip.none, children: children),
                    ),
                  ),
                ),
                Positioned(
                  left: half - 1,
                  top: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Container(
                      width: 2,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        boxShadow: [
                          BoxShadow(
                              color: Colors.black.withValues(alpha: 0.5), blurRadius: 4)
                        ],
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          );
        },
      );
    });
  }

  String _thumbFor(MediaClip c, double src) {
    if (!c.isVideo) return c.path;
    if (c.thumbs.isEmpty) return '';
    final i = (src / c.thumbStep).floor().clamp(0, c.thumbs.length - 1);
    return c.thumbs[i];
  }

  Widget _clipTile(MediaClip c, double left, double width, double top, bool selected) {
    const tileW = _videoH * 0.8;
    final n = math.max(1, (width / tileW).ceil());
    final kfs = c.keyframes;
    return Positioned(
      left: left,
      top: top,
      width: math.max(width, 6),
      height: _videoH,
      child: GestureDetector(
        onTap: () => ctl.select(selected ? null : Selection(SelKind.clip, c.id)),
        child: Container(
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
                color: selected ? Colors.white : Colors.black,
                width: selected ? 2.5 : 1),
          ),
          decoration: BoxDecoration(
            color: const Color(0xFF2A2A35),
            borderRadius: BorderRadius.circular(6),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(fit: StackFit.expand, children: [
            OverflowBox(
              alignment: Alignment.centerLeft,
              maxWidth: double.infinity,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(n, (k) {
                  final path = _thumbFor(c, c.trimStart + k * tileW / _pps * c.speed);
                  return SizedBox(
                    width: tileW,
                    height: _videoH,
                    child: path.isEmpty
                        ? const ColoredBox(color: Color(0xFF2A2A35))
                        : Image.file(File(path),
                            fit: BoxFit.cover,
                            cacheHeight: 120,
                            gaplessPlayback: true,
                            errorBuilder: (_, __, ___) =>
                                const ColoredBox(color: Color(0xFF2A2A35))),
                  );
                }),
              ),
            ),
            Positioned(
              left: 4,
              bottom: 3,
              child: _Badge(
                [
                  formatTime(c.duration, tenths: true),
                  if (c.speed != 1) '${c.speed.toStringAsFixed(c.speed % 1 == 0 ? 0 : 2)}x',
                  if (c.filter != 'none') filterById(c.filter).name,
                  if (c.effect != 'none') effectById(c.effect).name,
                ].join(' · '),
              ),
            ),
            if (c.isVideo && c.volume == 0)
              const Positioned(
                  right: 4,
                  top: 3,
                  child: Icon(Icons.volume_off, size: 14, color: Colors.white)),
            if (selected)
              for (final k in kfs)
                Positioned(
                  left: k.time * _pps - 5,
                  top: 2,
                  child: Transform.rotate(
                    angle: math.pi / 4,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFD54F),
                        border: Border.all(color: Colors.black, width: 1),
                      ),
                    ),
                  ),
                ),
          ]),
        ),
      ),
    );
  }

  Widget _handle(void Function(double ds) onDrag) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => ctl.checkpoint(),
        onHorizontalDragUpdate: (d) => onDrag(d.delta.dx / _pps),
        child: Container(
          width: 14,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(4),
          ),
          child: const Icon(Icons.drag_indicator, size: 12, color: Colors.black),
        ),
      );

  Widget _textBar(TextLayer t, double half, double top, bool selected) {
    final width = math.max(10.0, t.duration * _pps);
    final body = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => ctl.select(selected ? null : Selection(SelKind.text, t.id)),
      onHorizontalDragStart: selected ? (_) => ctl.checkpoint() : null,
      onHorizontalDragUpdate: selected
          ? (d) => ctl.mutate(() {
                final ds = math.max(-t.start, d.delta.dx / _pps);
                t.start += ds;
                t.end += ds;
              }, snapshot: false)
          : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: const Color(0xFF7C4DFF).withValues(alpha: selected ? 1 : 0.75),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Row(children: [
          const Icon(Icons.text_fields, size: 13, color: Colors.white),
          const SizedBox(width: 4),
          Expanded(
            child: Text(t.text.replaceAll('\n', ' '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Colors.white)),
          ),
        ]),
      ),
    );
    return Positioned(
      left: half + t.start * _pps - (selected ? 14 : 0),
      top: top + 2,
      width: width + (selected ? 28 : 0),
      height: _laneH - 4,
      child: Row(children: [
        if (selected)
          _handle((ds) => ctl.mutate(() {
                t.start = (t.start + ds).clamp(0.0, t.end - 0.2);
              }, snapshot: false)),
        Expanded(child: body),
        if (selected)
          _handle((ds) => ctl.mutate(() {
                t.end = math.max(t.start + 0.2, t.end + ds);
              }, snapshot: false)),
      ]),
    );
  }

  Widget _musicBar(MusicTrack m, double half, double top, double total, bool selected) {
    final len = math.max(0.5, math.min(m.sourceDuration - m.trimStart, total - m.start));
    final width = len * _pps;
    final beats = m.timelineBeats(m.start + len);
    return Positioned(
      left: half + m.start * _pps,
      top: top,
      width: width,
      height: _musicH - 4,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => ctl.select(selected ? null : const Selection(SelKind.music, 'music')),
        onHorizontalDragStart: selected ? (_) => ctl.checkpoint() : null,
        onHorizontalDragUpdate: selected
            ? (d) => ctl.mutate(() {
                  m.start = math.max(0, m.start + d.delta.dx / _pps);
                }, snapshot: false)
            : null,
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF00BFA5).withValues(alpha: selected ? 1 : 0.7),
            borderRadius: BorderRadius.circular(5),
            border: selected ? Border.all(color: Colors.white, width: 2) : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(children: [
            Positioned.fill(child: CustomPaint(painter: _WavePainter(m.name.hashCode))),
            for (final b in beats)
              Positioned(
                left: (b - m.start) * _pps - 2.5,
                top: 2,
                child: Container(
                  width: 5,
                  height: 5,
                  decoration: const BoxDecoration(
                      color: Color(0xFFFFEB3B), shape: BoxShape.circle),
                ),
              ),
            Positioned(
              left: 6,
              bottom: 3,
              child: Row(children: [
                const Icon(Icons.music_note, size: 12, color: Colors.white),
                Text(' ${m.name}',
                    style: const TextStyle(fontSize: 10, color: Colors.white)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(text,
            style: const TextStyle(fontSize: 9, color: Colors.white, height: 1.2)),
      );
}

class _TransitionButton extends StatelessWidget {
  const _TransitionButton({required this.active, required this.icon, required this.onTap});
  final bool active;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: active ? const Color(0xFFFF4081) : Colors.white,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: Colors.black, width: 1),
          ),
          child: Icon(active ? icon : Icons.unfold_more,
              size: 14, color: active ? Colors.white : Colors.black),
        ),
      );
}

class _DashedButton extends StatelessWidget {
  const _DashedButton({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(5),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: Colors.white24),
            color: Colors.white.withValues(alpha: 0.04),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 14, color: Colors.white70),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ]),
        ),
      );
}

class _RulerPainter extends CustomPainter {
  _RulerPainter(this.pps, this.total);
  final double pps;
  final double total;

  @override
  void paint(Canvas canvas, Size size) {
    const steps = [0.5, 1.0, 2.0, 5.0, 10.0, 15.0, 30.0, 60.0, 120.0];
    final major = steps.firstWhere((s) => s * pps >= 64, orElse: () => 300);
    final minor = major / 2;
    final paint = Paint()
      ..color = Colors.white38
      ..strokeWidth = 1;
    for (var i = 0;; i++) {
      final t = i * minor;
      if (t > total + major) break;
      final x = t * pps;
      final isMajor = i % 2 == 0;
      canvas.drawLine(Offset(x, size.height), Offset(x, size.height - (isMajor ? 8 : 4)), paint);
      if (isMajor) {
        final tp = TextPainter(
          text: TextSpan(
              text: formatTime(t),
              style: const TextStyle(fontSize: 9, color: Colors.white54)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x + 3, 2));
      }
    }
  }

  @override
  bool shouldRepaint(_RulerPainter old) => old.pps != pps || old.total != total;
}

/// Decorative pseudo-waveform for the music bar.
class _WavePainter extends CustomPainter {
  _WavePainter(this.seed);
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(seed);
    final paint = Paint()..color = Colors.white.withValues(alpha: 0.25);
    for (var x = 0.0; x < size.width; x += 3) {
      final h = (0.2 + rnd.nextDouble() * 0.6) * size.height;
      canvas.drawRect(Rect.fromLTWH(x, (size.height - h) / 2, 2, h), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.seed != seed;
}
